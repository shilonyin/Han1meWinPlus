use std::collections::HashMap;
use std::io::Read;
use std::net::{IpAddr, SocketAddr};
use std::sync::{Arc, Mutex as StdMutex, OnceLock};
use std::time::{Duration, Instant};

use bytes::Bytes;
use http_body_util::{BodyExt, Full};
use hyper::client::conn::{http1, http2};
use hyper::header::{HeaderName, HeaderValue, ACCEPT_ENCODING, CONTENT_ENCODING, CONTENT_LENGTH, HOST};
use hyper::{Method, Request, Uri};
use hyper_util::rt::{TokioExecutor, TokioIo, TokioTimer};
use rustls::client::EchStatus;
use rustls::pki_types::ServerName;
use rustls::{ClientConfig, Error as TlsError};
use serde::{Deserialize, Serialize};
use tokio::net::TcpStream;
use tokio::runtime::{Builder as RtBuilder, Runtime};
use tokio::sync::{Mutex as AsyncMutex, Notify};
use tokio_rustls::TlsConnector;

use crate::{
    get_or_build_client_config, RET_ECH_REJECTED, RET_ERR_ARGS, RET_ERR_ECH_CONFIG, RET_ERR_TCP,
    RET_ERR_TLS, RET_OK,
};

const STAGGER_MS: u64 = 120;
const MAX_RACE_IPS: usize = 4;
const H2_KEEPALIVE_SECS: u64 = 30;
const H2_STREAM_WINDOW_BYTES: u32 = 2 * 1024 * 1024;
const H2_CONN_WINDOW_BYTES: u32 = 8 * 1024 * 1024;
const H2_MAX_FRAME_BYTES: u32 = 64 * 1024;
const POOL_MAX_HOSTS: usize = 32;

static RUNTIME: OnceLock<Runtime> = OnceLock::new();
static H2_POOL: OnceLock<AsyncMutex<HashMap<PoolKey, PooledH2>>> = OnceLock::new();
static CONNECT_LOCKS: OnceLock<StdMutex<HashMap<PoolKey, Arc<Notify>>>> = OnceLock::new();

#[derive(Clone, Debug, Eq, PartialEq, Hash)]
struct PoolKey {
    host: String,
    port: u16,
    allow_bad_cert: u8,
}

#[derive(Clone)]
struct PooledH2 {
    sender: http2::SendRequest<Full<Bytes>>,
    winner_ip: String,
    created_at: Instant,
}

#[derive(Deserialize)]
pub struct NativeHttpRequest {
    pub method: String,
    pub url: String,
    pub host: String,
    pub port: u16,
    pub ips: Vec<String>,
    #[serde(default)]
    pub headers: Vec<(String, String)>,
    #[serde(default = "default_timeout_ms")]
    pub timeout_ms: u32,
    #[serde(default)]
    pub allow_bad_cert: u8,
}

fn default_timeout_ms() -> u32 {
    15_000
}

#[derive(Serialize)]
pub struct NativeHttpMeta {
    pub status: u16,
    pub headers: HashMap<String, Vec<String>>,
    pub winner_ip: String,
    pub protocol: String,
    pub reused: bool,
    pub connect_ms: u64,
    pub total_ms: u64,
    pub ech_rejected: bool,
    pub error: Option<String>,
}

fn runtime() -> &'static Runtime {
    RUNTIME.get_or_init(|| {
        RtBuilder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .thread_name("han1me-ech-h2")
            .build()
            .expect("failed to build tokio runtime")
    })
}

fn h2_pool() -> &'static AsyncMutex<HashMap<PoolKey, PooledH2>> {
    H2_POOL.get_or_init(|| AsyncMutex::new(HashMap::new()))
}

fn connect_locks() -> &'static StdMutex<HashMap<PoolKey, Arc<Notify>>> {
    CONNECT_LOCKS.get_or_init(|| StdMutex::new(HashMap::new()))
}

/// 取消安全的 Single-flight 建连锁守卫：无论任务正常返回还是被 `timeout` 取消，
/// `Drop` 时都会同步移除锁表项并唤醒所有等待者，杜绝永久挂起。
struct ConnectLockGuard {
    key: PoolKey,
    notify: Arc<Notify>,
}

impl Drop for ConnectLockGuard {
    fn drop(&mut self) {
        if let Ok(mut locks) = connect_locks().lock() {
            if let Some(current) = locks.get(&self.key) {
                if Arc::ptr_eq(current, &self.notify) {
                    locks.remove(&self.key);
                }
            }
        }
        self.notify.notify_waiters();
    }
}

pub fn reset_pool() {
    if let Some(rt) = RUNTIME.get() {
        rt.block_on(async {
            let mut guard = h2_pool().lock().await;
            guard.clear();
        });
    }
}

/// 纯测速：在 tokio 中执行单 IP 的 TCP + TLS 1.3 ECH 握手并返回精确耗时（毫秒），不建中继。
pub fn probe_ip(
    host: &str,
    ip_str: &str,
    port: u16,
    ech_bytes: &[u8],
    timeout_ms: u32,
    allow_bad_cert: u8,
) -> Result<u32, (i32, String)> {
    let ip: IpAddr = ip_str
        .parse()
        .map_err(|e| (RET_ERR_ARGS, format!("invalid ip: {e}")))?;
    let config = get_or_build_client_config(ech_bytes, allow_bad_cert, true)
        .map_err(|msg| (RET_ERR_ECH_CONFIG, msg))?;
    let server_name = ServerName::try_from(host.to_owned())
        .map_err(|e| (RET_ERR_ARGS, format!("invalid host: {e}")))?;
    let timeout = Duration::from_millis(timeout_ms.clamp(400, 15_000) as u64);

    runtime().block_on(async move {
        let start = Instant::now();
        let res = tokio::time::timeout(timeout, async {
            let tcp = TcpStream::connect(SocketAddr::new(ip, port))
                .await
                .map_err(|e| (RET_ERR_TCP, format!("tcp connect failed: {e}")))?;
            let _ = tcp.set_nodelay(true);
            let connector = TlsConnector::from(config);
            let tls = connector.connect(server_name, tcp).await.map_err(|e| {
                if is_ech_rejection_io(&e) {
                    (RET_ECH_REJECTED, format!("ech rejected: {e}"))
                } else {
                    (RET_ERR_TLS, format!("tls handshake failed: {e}"))
                }
            })?;
            let (_, conn) = tls.get_ref();
            if conn.ech_status() != EchStatus::Accepted {
                return Err((
                    RET_ECH_REJECTED,
                    format!("ech not accepted: {:?}", conn.ech_status()),
                ));
            }
            Ok::<(), (i32, String)>(())
        })
        .await;
        match res {
            Ok(Ok(())) => Ok(start.elapsed().as_millis().min(u32::MAX as u128) as u32),
            Ok(Err(e)) => Err(e),
            Err(_) => Err((RET_ERR_TCP, "probe timed out".to_owned())),
        }
    })
}

/// 预热并缓存面向 `(host, port)` 的 HTTP/2 + TLS 1.3 ECH 长连接。
pub fn preconnect(
    host: &str,
    ips: Vec<String>,
    port: u16,
    ech_bytes: &[u8],
    timeout_ms: u32,
    allow_bad_cert: u8,
) -> Result<(String, u32), (i32, String)> {
    if host.is_empty() || ips.is_empty() {
        return Err((RET_ERR_ARGS, "empty host or ips".to_owned()));
    }
    let config = get_or_build_client_config(ech_bytes, allow_bad_cert, true)
        .map_err(|msg| (RET_ERR_ECH_CONFIG, msg))?;
    let key = PoolKey {
        host: host.to_owned(),
        port,
        allow_bad_cert: if allow_bad_cert != 0 { 1 } else { 0 },
    };
    let timeout = Duration::from_millis(timeout_ms.clamp(500, 20_000) as u64);

    runtime().block_on(async move {
        let start = Instant::now();
        if let Some(existing) = take_ready_h2(&key).await {
            return Ok((existing.winner_ip, 0));
        }
        let outcome = race_connect_tls(&key.host, &ips, key.port, config, timeout).await?;
        let winner_ip = outcome.winner_ip.clone();
        if outcome.is_h2 {
            let io = TokioIo::new(outcome.stream);
            if let Ok((sender, conn)) = http2::Builder::new(TokioExecutor::new())
                .timer(TokioTimer::new())
                .initial_stream_window_size(H2_STREAM_WINDOW_BYTES)
                .initial_connection_window_size(H2_CONN_WINDOW_BYTES)
                .max_frame_size(H2_MAX_FRAME_BYTES)
                .keep_alive_interval(Duration::from_secs(H2_KEEPALIVE_SECS))
                .keep_alive_timeout(Duration::from_secs(15))
                .keep_alive_while_idle(true)
                .handshake::<_, Full<Bytes>>(io)
                .await
            {
                tokio::spawn(async move {
                    let _ = conn.await;
                });
                store_h2(
                    key,
                    PooledH2 {
                        sender,
                        winner_ip: winner_ip.clone(),
                        created_at: Instant::now(),
                    },
                )
                .await;
            }
        }
        Ok((winner_ip, start.elapsed().as_millis().min(u32::MAX as u128) as u32))
    })
}

/// 通过原生 TLS 1.3 ECH + HTTP/2 多路复用 + Brotli/Gzip 发起一次完整 HTTP 请求。
pub fn execute_http_request(
    req: NativeHttpRequest,
    body: Vec<u8>,
    ech_bytes: &[u8],
) -> (NativeHttpMeta, Vec<u8>) {
    let total_start = Instant::now();
    let config = match get_or_build_client_config(ech_bytes, req.allow_bad_cert, true) {
        Ok(c) => c,
        Err(msg) => {
            return (
                error_meta(total_start, false, msg),
                Vec::new(),
            );
        }
    };
    if req.host.is_empty() || req.ips.is_empty() {
        return (
            error_meta(total_start, false, "empty host or candidate ips".to_owned()),
            Vec::new(),
        );
    }

    let timeout = Duration::from_millis(req.timeout_ms.clamp(1000, 45_000) as u64);
    let key = PoolKey {
        host: req.host.clone(),
        port: req.port,
        allow_bad_cert: if req.allow_bad_cert != 0 { 1 } else { 0 },
    };

    let result = runtime().block_on(async move {
        tokio::time::timeout(timeout, execute_async(req, body, key, config, timeout)).await
    });

    match result {
        Ok(Ok((mut meta, out_body))) => {
            meta.total_ms = total_start.elapsed().as_millis() as u64;
            (meta, out_body)
        }
        Ok(Err((ech_rejected, msg))) => (error_meta(total_start, ech_rejected, msg), Vec::new()),
        Err(_) => (
            error_meta(total_start, false, "http request timed out".to_owned()),
            Vec::new(),
        ),
    }
}

fn error_meta(start: Instant, ech_rejected: bool, msg: String) -> NativeHttpMeta {
    NativeHttpMeta {
        status: 0,
        headers: HashMap::new(),
        winner_ip: String::new(),
        protocol: String::new(),
        reused: false,
        connect_ms: 0,
        total_ms: start.elapsed().as_millis() as u64,
        ech_rejected,
        error: Some(msg),
    }
}

async fn execute_async(
    req: NativeHttpRequest,
    body: Vec<u8>,
    key: PoolKey,
    config: Arc<ClientConfig>,
    timeout: Duration,
) -> Result<(NativeHttpMeta, Vec<u8>), (bool, String)> {
    let method = Method::from_bytes(req.method.as_bytes())
        .map_err(|e| (false, format!("invalid method: {e}")))?;
    let is_idempotent = method == Method::GET || method == Method::HEAD;

    // 1. 优先 0ms 复用现有 HTTP/2 多路复用连接。
    if let Some(mut pooled) = take_ready_h2(&key).await {
        let hyper_req = build_hyper_request(&method, &req.url, &req.host, &req.headers, body.clone(), true)?;
        match send_on_h2(&mut pooled.sender, hyper_req).await {
            Ok((status, mut headers, raw_body)) => {
                let decoded = decompress_body(&mut headers, raw_body);
                return Ok((
                    NativeHttpMeta {
                        status,
                        headers,
                        winner_ip: pooled.winner_ip,
                        protocol: "h2".to_owned(),
                        reused: true,
                        connect_ms: 0,
                        total_ms: 0,
                        ech_rejected: false,
                        error: None,
                    },
                    decoded,
                ));
            }
            Err(err) => {
                evict_h2(&key, pooled.created_at).await;
                if !is_idempotent {
                    return Err((false, format!("h2 reused stream failed: {err}")));
                }
                // 幂等 GET/HEAD 复用旧连接断链时自动新建连接重试一次。
            }
        }
    }

    // 2. Single-flight 建连协调：并发到达同主机的多个请求共用一条 H2 连接，避免重复 TLS 握手。
    // 在持有互斥锁期间先创建并 enable Notified 未来，消除释锁到 await 之间的唤醒丢失窗口。
    let mut waited_notified = None;
    let mut lock_guard = None;
    {
        let mut locks = connect_locks()
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some(notify) = locks.get(&key) {
            let mut fut = Box::pin(notify.clone().notified_owned());
            fut.as_mut().enable();
            waited_notified = Some(fut);
        } else {
            let notify = Arc::new(Notify::new());
            locks.insert(key.clone(), notify.clone());
            lock_guard = Some(ConnectLockGuard {
                key: key.clone(),
                notify,
            });
        }
    }

    if let Some(notified) = waited_notified {
        let _ = tokio::time::timeout(Duration::from_secs(6), notified).await;
        if let Some(mut pooled) = take_ready_h2(&key).await {
            let hyper_req =
                build_hyper_request(&method, &req.url, &req.host, &req.headers, body.clone(), true)?;
            if let Ok((status, mut headers, raw_body)) = send_on_h2(&mut pooled.sender, hyper_req).await {
                let decoded = decompress_body(&mut headers, raw_body);
                return Ok((
                    NativeHttpMeta {
                        status,
                        headers,
                        winner_ip: pooled.winner_ip,
                        protocol: "h2".to_owned(),
                        reused: true,
                        connect_ms: 0,
                        total_ms: 0,
                        ech_rejected: false,
                        error: None,
                    },
                    decoded,
                ));
            }
        }
        // 前导连接未建出 H2，回退独立建连。
        return connect_and_send(req, method, body, key, config, timeout, false, None).await;
    }

    // 持有取消安全守卫，H2 握手入池瞬间即刻释放以唤醒等待者，若中途取消/失败则 Drop 兜底释放。
    connect_and_send(req, method, body, key, config, timeout, true, lock_guard).await
}

async fn connect_and_send(
    req: NativeHttpRequest,
    method: Method,
    body: Vec<u8>,
    key: PoolKey,
    config: Arc<ClientConfig>,
    timeout: Duration,
    store_in_pool: bool,
    mut lock_guard: Option<ConnectLockGuard>,
) -> Result<(NativeHttpMeta, Vec<u8>), (bool, String)> {
    let connect_start = Instant::now();
    let connect_timeout = timeout.min(Duration::from_secs(10));
    let outcome = race_connect_tls(&req.host, &req.ips, req.port, config, connect_timeout)
        .await
        .map_err(|(code, msg)| (code == RET_ECH_REJECTED, msg))?;
    let connect_ms = connect_start.elapsed().as_millis() as u64;
    let winner_ip = outcome.winner_ip;

    if outcome.is_h2 {
        let io = TokioIo::new(outcome.stream);
        let (mut sender, conn) = http2::Builder::new(TokioExecutor::new())
            .timer(TokioTimer::new())
            .initial_stream_window_size(H2_STREAM_WINDOW_BYTES)
            .initial_connection_window_size(H2_CONN_WINDOW_BYTES)
            .max_frame_size(H2_MAX_FRAME_BYTES)
            .keep_alive_interval(Duration::from_secs(H2_KEEPALIVE_SECS))
            .keep_alive_timeout(Duration::from_secs(15))
            .keep_alive_while_idle(true)
            .handshake::<_, Full<Bytes>>(io)
            .await
            .map_err(|e| (false, format!("h2 handshake failed: {e}")))?;
        tokio::spawn(async move {
            let _ = conn.await;
        });
        let created_at = Instant::now();
        if store_in_pool {
            store_h2(
                key.clone(),
                PooledH2 {
                    sender: sender.clone(),
                    winner_ip: winner_ip.clone(),
                    created_at,
                },
            )
            .await;
        }
        // H2 连接已就绪入池：不等首条响应体下完，立即释放单飞锁让并发等待者 0ms 复用！
        drop(lock_guard.take());
        let hyper_req = build_hyper_request(&method, &req.url, &req.host, &req.headers, body, true)?;
        let (status, mut headers, raw_body) = send_on_h2(&mut sender, hyper_req)
            .await
            .map_err(|e| (false, format!("h2 request failed: {e}")))?;
        let decoded = decompress_body(&mut headers, raw_body);
        Ok((
            NativeHttpMeta {
                status,
                headers,
                winner_ip,
                protocol: "h2".to_owned(),
                reused: false,
                connect_ms,
                total_ms: 0,
                ech_rejected: false,
                error: None,
            },
            decoded,
        ))
    } else {
        // 协议为 HTTP/1.1 无法多路复用，立即唤醒等待者各自独立建连。
        drop(lock_guard.take());
        let io = TokioIo::new(outcome.stream);
        let (mut sender, conn) = http1::Builder::new()
            .handshake::<_, Full<Bytes>>(io)
            .await
            .map_err(|e| (false, format!("h1 handshake failed: {e}")))?;
        tokio::spawn(async move {
            let _ = conn.await;
        });
        let hyper_req = build_hyper_request(&method, &req.url, &req.host, &req.headers, body, false)?;
        let response = sender
            .send_request(hyper_req)
            .await
            .map_err(|e| (false, format!("h1 request failed: {e}")))?;
        let (status, mut headers, raw_body) = collect_response(response).await?;
        let decoded = decompress_body(&mut headers, raw_body);
        Ok((
            NativeHttpMeta {
                status,
                headers,
                winner_ip,
                protocol: "h1".to_owned(),
                reused: false,
                connect_ms,
                total_ms: 0,
                ech_rejected: false,
                error: None,
            },
            decoded,
        ))
    }
}

struct TlsRaceOutcome {
    stream: tokio_rustls::client::TlsStream<TcpStream>,
    winner_ip: String,
    is_h2: bool,
}

/// 原生 120ms 错峰 Happy Eyeballs 并发竞速（最多 4 路并发），最快完成 TCP + TLS 1.3 ECH 握手者胜出。
async fn race_connect_tls(
    host: &str,
    ips: &[String],
    port: u16,
    config: Arc<ClientConfig>,
    total_timeout: Duration,
) -> Result<TlsRaceOutcome, (i32, String)> {
    let parsed_ips: Vec<(String, IpAddr)> = ips
        .iter()
        .filter_map(|raw| raw.parse::<IpAddr>().ok().map(|ip| (raw.clone(), ip)))
        .take(8)
        .collect();
    if parsed_ips.is_empty() {
        return Err((RET_ERR_ARGS, "no valid candidate ip".to_owned()));
    }

    let deadline = Instant::now() + total_timeout;
    let (tx, mut rx) = tokio::sync::mpsc::channel::<Result<TlsRaceOutcome, (i32, String)>>(MAX_RACE_IPS + 2);
    let mut handles = Vec::new();
    let mut completed = 0usize;
    let mut last_err = (RET_ERR_TCP, "all candidates failed".to_owned());

    let spawn_one = |idx: usize,
                     tx: tokio::sync::mpsc::Sender<Result<TlsRaceOutcome, (i32, String)>>,
                     handles: &mut Vec<tokio::task::JoinHandle<()>>| {
        let (ip_str, ip_addr) = parsed_ips[idx].clone();
        let host_owned = host.to_owned();
        let cfg = config.clone();
        let per_attempt = Duration::from_secs(4);
        let handle = tokio::spawn(async move {
            let res = tokio::time::timeout(per_attempt, async {
                let tcp = TcpStream::connect(SocketAddr::new(ip_addr, port))
                    .await
                    .map_err(|e| (RET_ERR_TCP, format!("tcp {ip_str}: {e}")))?;
                let _ = tcp.set_nodelay(true);
                let server_name = ServerName::try_from(host_owned)
                    .map_err(|e| (RET_ERR_ARGS, format!("server name: {e}")))?;
                let connector = TlsConnector::from(cfg);
                let tls = connector.connect(server_name, tcp).await.map_err(|e| {
                    if is_ech_rejection_io(&e) {
                        (RET_ECH_REJECTED, format!("ech rejected {ip_str}: {e}"))
                    } else {
                        (RET_ERR_TLS, format!("tls {ip_str}: {e}"))
                    }
                })?;
                let (_, conn) = tls.get_ref();
                if conn.ech_status() != EchStatus::Accepted {
                    return Err((
                        RET_ECH_REJECTED,
                        format!("ech not accepted {ip_str}: {:?}", conn.ech_status()),
                    ));
                }
                let is_h2 = conn.alpn_protocol() == Some(b"h2".as_slice());
                Ok(TlsRaceOutcome {
                    stream: tls,
                    winner_ip: ip_str,
                    is_h2,
                })
            })
            .await;
            let final_res = match res {
                Ok(inner) => inner,
                Err(_) => Err((RET_ERR_TCP, "attempt timed out".to_owned())),
            };
            let _ = tx.send(final_res).await;
        });
        handles.push(handle);
    };

    // 启动首轮（先打第 1 个最优 IP，120ms 未连上立即错峰并发补发第 2/3/4 个）。
    spawn_one(0, tx.clone(), &mut handles);
    let mut launched = 1usize;

    let winner = loop {
        let now = Instant::now();
        if now >= deadline {
            break Err((RET_ERR_TCP, "race connect budget exceeded".to_owned()));
        }
        let in_flight = launched - completed;
        if in_flight == 0 && launched >= parsed_ips.len() {
            break Err(last_err);
        }
        let can_launch_more = launched < parsed_ips.len() && in_flight < MAX_RACE_IPS;
        let wait_dur = if can_launch_more {
            Duration::from_millis(STAGGER_MS).min(deadline.saturating_duration_since(now))
        } else {
            deadline.saturating_duration_since(now)
        };

        match tokio::time::timeout(wait_dur, rx.recv()).await {
            Ok(Some(Ok(ok))) => break Ok(ok),
            Ok(Some(Err(err))) => {
                completed += 1;
                last_err = err;
                // 有连接快速失败时无需干等 120ms，立刻补发下一个候选。
                if launched < parsed_ips.len() && (launched - completed) < MAX_RACE_IPS {
                    spawn_one(launched, tx.clone(), &mut handles);
                    launched += 1;
                }
            }
            Ok(None) => break Err(last_err),
            Err(_) => {
                if launched < parsed_ips.len() && (launched - completed) < MAX_RACE_IPS {
                    spawn_one(launched, tx.clone(), &mut handles);
                    launched += 1;
                }
            }
        }
    };

    // 取消落后的并发建连任务，立即释放套接字。
    for handle in handles {
        handle.abort();
    }
    winner
}

fn is_ech_rejection_io(err: &std::io::Error) -> bool {
    if let Some(inner) = err.get_ref().and_then(|r| r.downcast_ref::<TlsError>()) {
        matches!(
            inner,
            TlsError::PeerIncompatible(
                rustls::PeerIncompatible::ServerRejectedEncryptedClientHello(_),
            ) | TlsError::InvalidEncryptedClientHello(_)
        )
    } else {
        false
    }
}

async fn take_ready_h2(key: &PoolKey) -> Option<PooledH2> {
    let candidate = {
        let guard = h2_pool().lock().await;
        guard.get(key).cloned()
    }?;
    if candidate.sender.is_closed() {
        evict_h2(key, candidate.created_at).await;
        return None;
    }
    let mut probe = candidate.sender.clone();
    match tokio::time::timeout(Duration::from_millis(150), probe.ready()).await {
        Ok(Ok(())) => Some(candidate),
        _ => {
            evict_h2(key, candidate.created_at).await;
            None
        }
    }
}

async fn store_h2(key: PoolKey, entry: PooledH2) {
    let mut guard = h2_pool().lock().await;
    if guard.len() >= POOL_MAX_HOSTS && !guard.contains_key(&key) {
        if let Some(oldest_key) = guard
            .iter()
            .min_by_key(|(_, v)| v.created_at)
            .map(|(k, _)| k.clone())
        {
            guard.remove(&oldest_key);
        }
    }
    guard.insert(key, entry);
}

async fn evict_h2(key: &PoolKey, created_at: Instant) {
    let mut guard = h2_pool().lock().await;
    if let Some(existing) = guard.get(key) {
        if existing.created_at == created_at {
            guard.remove(key);
        }
    }
}

fn build_hyper_request(
    method: &Method,
    raw_url: &str,
    host: &str,
    headers: &[(String, String)],
    body: Vec<u8>,
    is_h2: bool,
) -> Result<Request<Full<Bytes>>, (bool, String)> {
    let uri: Uri = raw_url
        .parse()
        .map_err(|e| (false, format!("invalid uri: {e}")))?;
    let path_and_query = uri
        .path_and_query()
        .map(|pq| pq.as_str())
        .unwrap_or("/");
    let req_uri: Uri = if is_h2 {
        uri
    } else {
        path_and_query
            .parse()
            .map_err(|e| (false, format!("invalid path: {e}")))?
    };

    let mut builder = Request::builder().method(method).uri(req_uri);
    let mut has_accept_encoding = false;
    let mut has_host = false;
    for (name, value) in headers {
        let lower = name.to_ascii_lowercase();
        if lower == "connection" || lower == "transfer-encoding" || lower == "keep-alive" {
            continue;
        }
        if lower == "host" {
            has_host = true;
            if is_h2 {
                // HTTP/2 使用 :authority 伪头，禁止额外附带 host 头冲突。
                continue;
            }
        }
        if lower == "accept-encoding" {
            has_accept_encoding = true;
        }
        if let (Ok(hn), Ok(hv)) = (
            HeaderName::from_bytes(name.as_bytes()),
            HeaderValue::from_str(value),
        ) {
            builder = builder.header(hn, hv);
        }
    }
    if !is_h2 && !has_host {
        if let Ok(hv) = HeaderValue::from_str(host) {
            builder = builder.header(HOST, hv);
        }
    }
    if !has_accept_encoding {
        builder = builder.header(ACCEPT_ENCODING, HeaderValue::from_static("br, gzip"));
    }
    builder
        .body(Full::new(Bytes::from(body)))
        .map_err(|e| (false, format!("build request failed: {e}")))
}

async fn send_on_h2(
    sender: &mut http2::SendRequest<Full<Bytes>>,
    req: Request<Full<Bytes>>,
) -> Result<(u16, HashMap<String, Vec<String>>, Vec<u8>), String> {
    sender
        .ready()
        .await
        .map_err(|e| format!("h2 not ready: {e}"))?;
    let response = sender
        .send_request(req)
        .await
        .map_err(|e| format!("h2 send failed: {e}"))?;
    collect_response(response)
        .await
        .map_err(|(_, msg)| msg)
}

async fn collect_response(
    response: hyper::Response<hyper::body::Incoming>,
) -> Result<(u16, HashMap<String, Vec<String>>, Vec<u8>), (bool, String)> {
    let status = response.status().as_u16();
    let mut headers_map: HashMap<String, Vec<String>> = HashMap::new();
    for (name, value) in response.headers().iter() {
        if let Ok(v) = value.to_str() {
            headers_map
                .entry(name.as_str().to_ascii_lowercase())
                .or_default()
                .push(v.to_owned());
        }
    }
    let collected = response
        .into_body()
        .collect()
        .await
        .map_err(|e| (false, format!("read body failed: {e}")))?;
    Ok((status, headers_map, collected.to_bytes().to_vec()))
}

fn decompress_body(headers: &mut HashMap<String, Vec<String>>, raw: Vec<u8>) -> Vec<u8> {
    if raw.is_empty() {
        return raw;
    }
    let encoding = headers
        .get(CONTENT_ENCODING.as_str())
        .and_then(|v| v.first())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    if encoding.contains("br") {
        let mut decoder = brotli::Decompressor::new(raw.as_slice(), 4096);
        let mut out = Vec::with_capacity(raw.len() * 3);
        if decoder.read_to_end(&mut out).is_ok() {
            headers.remove(CONTENT_ENCODING.as_str());
            headers.remove(CONTENT_LENGTH.as_str());
            return out;
        }
    } else if encoding.contains("gzip") {
        let mut decoder = flate2::read::GzDecoder::new(raw.as_slice());
        let mut out = Vec::with_capacity(raw.len() * 3);
        if decoder.read_to_end(&mut out).is_ok() {
            headers.remove(CONTENT_ENCODING.as_str());
            headers.remove(CONTENT_LENGTH.as_str());
            return out;
        }
    } else if encoding.contains("deflate") {
        let mut decoder = flate2::read::ZlibDecoder::new(raw.as_slice());
        let mut out = Vec::with_capacity(raw.len() * 3);
        if decoder.read_to_end(&mut out).is_ok() {
            headers.remove(CONTENT_ENCODING.as_str());
            headers.remove(CONTENT_LENGTH.as_str());
            return out;
        }
    }
    raw
}

pub fn into_raw_parts(mut vec: Vec<u8>) -> (*mut u8, usize, usize) {
    let ptr = vec.as_mut_ptr();
    let len = vec.len();
    let cap = vec.capacity();
    std::mem::forget(vec);
    (ptr, len, cap)
}

pub fn ok_code() -> i32 {
    RET_OK
}
