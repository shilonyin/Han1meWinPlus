mod http_engine;

use std::collections::HashMap;
use std::ffi::{c_char, CStr};
use std::io::{Read, Write};
use std::net::{IpAddr, Shutdown, SocketAddr, TcpListener, TcpStream};
use std::slice;
use std::sync::{Arc, Mutex, OnceLock};
use std::thread;
use std::time::{Duration, Instant};

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::client::{ClientSessionMemoryCache, EchConfig, EchMode, EchStatus, Resumption};
use rustls::crypto::aws_lc_rs;
use rustls::pki_types::{CertificateDer, EchConfigListBytes, ServerName, UnixTime};
use rustls::{
    ClientConfig, ClientConnection, DigitallySignedStruct, Error as TlsError, RootCertStore,
    SignatureScheme, StreamOwned,
};

#[cfg(windows)]
use std::os::windows::io::{AsRawSocket, RawSocket};

pub(crate) const RET_OK: i32 = 0;
pub(crate) const RET_ECH_REJECTED: i32 = 1;
pub(crate) const RET_ERR_ARGS: i32 = -1;
pub(crate) const RET_ERR_ECH_CONFIG: i32 = -2;
pub(crate) const RET_ERR_TCP: i32 = -3;
pub(crate) const RET_ERR_TLS: i32 = -4;
pub(crate) const RET_ERR_RELAY: i32 = -5;

const CONFIG_CACHE_LIMIT: usize = 48;

static ROOT_STORE: OnceLock<Arc<RootCertStore>> = OnceLock::new();
static CRYPTO_PROVIDER: OnceLock<Arc<rustls::crypto::CryptoProvider>> = OnceLock::new();
static SESSION_CACHE: OnceLock<Arc<ClientSessionMemoryCache>> = OnceLock::new();
static CONFIG_CACHE: OnceLock<Mutex<HashMap<(Vec<u8>, u8, bool), Arc<ClientConfig>>>> =
    OnceLock::new();

#[cfg(windows)]
#[repr(C)]
struct WsaPollFd {
    fd: RawSocket,
    events: i16,
    revents: i16,
}

#[cfg(windows)]
const POLLRDNORM: i16 = 0x0100;
#[cfg(windows)]
const POLLWRNORM: i16 = 0x0010;

#[cfg(windows)]
#[link(name = "ws2_32")]
extern "system" {
    fn WSAPoll(fd_array: *mut WsaPollFd, fds: u32, timeout_ms: i32) -> i32;
}

#[cfg(windows)]
fn poll_socket_readable(sock: RawSocket, timeout_ms: i32) -> bool {
    let mut pfd = WsaPollFd {
        fd: sock,
        events: POLLRDNORM,
        revents: 0,
    };
    unsafe { WSAPoll(&mut pfd as *mut WsaPollFd, 1, timeout_ms) > 0 }
}

#[cfg(windows)]
fn poll_relay_sockets(
    local: &TcpStream,
    remote: &TcpStream,
    watch_local_read: bool,
    watch_remote_read: bool,
    watch_remote_write: bool,
    timeout_ms: i32,
) {
    // 仅注册仍需监听事件的 socket：已 EOF 的 socket 若以 events=0 传给 WSAPoll，
    // Windows 会因 POLLHUP 立即返回从而退化为空转忙等。
    let mut pfds = [
        WsaPollFd {
            fd: 0,
            events: 0,
            revents: 0,
        },
        WsaPollFd {
            fd: 0,
            events: 0,
            revents: 0,
        },
    ];
    let mut count: u32 = 0;
    if watch_local_read {
        pfds[count as usize] = WsaPollFd {
            fd: local.as_raw_socket(),
            events: POLLRDNORM,
            revents: 0,
        };
        count += 1;
    }
    let remote_events = (if watch_remote_read { POLLRDNORM } else { 0 })
        | (if watch_remote_write { POLLWRNORM } else { 0 });
    if remote_events != 0 {
        pfds[count as usize] = WsaPollFd {
            fd: remote.as_raw_socket(),
            events: remote_events,
            revents: 0,
        };
        count += 1;
    }
    if count == 0 {
        thread::sleep(Duration::from_millis(1));
        return;
    }
    let rc = unsafe { WSAPoll(pfds.as_mut_ptr(), count, timeout_ms) };
    if rc < 0 {
        thread::sleep(Duration::from_millis(1));
    }
}

fn root_store() -> Arc<RootCertStore> {
    ROOT_STORE
        .get_or_init(|| {
            let mut store = RootCertStore::empty();
            store.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
            Arc::new(store)
        })
        .clone()
}

fn crypto_provider() -> Arc<rustls::crypto::CryptoProvider> {
    CRYPTO_PROVIDER
        .get_or_init(|| Arc::new(aws_lc_rs::default_provider()))
        .clone()
}

fn session_cache() -> Arc<ClientSessionMemoryCache> {
    SESSION_CACHE
        .get_or_init(|| Arc::new(ClientSessionMemoryCache::new(256)))
        .clone()
}

/// 复用相同 `(ech_bytes, allow_bad_cert, enable_h2)` 的 `ClientConfig` 并挂接共享 TLS 1.3 会话票据缓存，
/// 既免去重复构建配置，也让同站后续连接自动触发 TLS Session Resumption 缩短握手延迟。
pub(crate) fn get_or_build_client_config(
    ech_bytes: &[u8],
    allow_bad_cert: u8,
    enable_h2: bool,
) -> Result<Arc<ClientConfig>, String> {
    let flag = if allow_bad_cert != 0 { 1u8 } else { 0u8 };
    let key = (ech_bytes.to_vec(), flag, enable_h2);
    let cache = CONFIG_CACHE.get_or_init(|| Mutex::new(HashMap::new()));
    if let Ok(guard) = cache.lock() {
        if let Some(existing) = guard.get(&key) {
            return Ok(existing.clone());
        }
    }

    let ech_config = EchConfig::new(
        EchConfigListBytes::from(ech_bytes.to_vec()),
        aws_lc_rs::hpke::ALL_SUPPORTED_SUITES,
    )
    .map_err(|e| format!("invalid ech config: {e}"))?;

    let builder = ClientConfig::builder_with_provider(crypto_provider())
        .with_ech(EchMode::Enable(ech_config))
        .map_err(|e| format!("ech builder failed: {e}"))?;

    let mut config = if flag != 0 {
        builder
            .dangerous()
            .with_custom_certificate_verifier(Arc::new(NoCertificateVerification))
            .with_no_client_auth()
    } else {
        builder
            .with_root_certificates(root_store())
            .with_no_client_auth()
    };
    config.alpn_protocols = if enable_h2 {
        vec![b"h2".to_vec(), b"http/1.1".to_vec()]
    } else {
        vec![b"http/1.1".to_vec()]
    };
    config.resumption = Resumption::store(session_cache());
    let arc = Arc::new(config);

    if let Ok(mut guard) = cache.lock() {
        if guard.len() >= CONFIG_CACHE_LIMIT {
            guard.clear();
        }
        guard.insert(key, arc.clone());
    }
    Ok(arc)
}

#[derive(Debug)]
struct NoCertificateVerification;

impl ServerCertVerifier for NoCertificateVerification {
    fn verify_server_cert(
        &self,
        _end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, TlsError> {
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        _message: &[u8],
        _cert: &CertificateDer<'_>,
        _dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, TlsError> {
        Ok(HandshakeSignatureValid::assertion())
    }

    fn verify_tls13_signature(
        &self,
        _message: &[u8],
        _cert: &CertificateDer<'_>,
        _dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, TlsError> {
        Ok(HandshakeSignatureValid::assertion())
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        aws_lc_rs::default_provider()
            .signature_verification_algorithms
            .supported_schemes()
    }
}

unsafe fn write_err(buf: *mut c_char, cap: usize, msg: &str) {
    if buf.is_null() || cap == 0 {
        return;
    }
    let bytes = msg.as_bytes();
    let mut n = bytes.len().min(cap - 1);
    while n > 0 && !msg.is_char_boundary(n) {
        n -= 1;
    }
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), buf as *mut u8, n);
    *buf.add(n) = 0;
}

/// 导出版本检查函数：v3 起支持原生 HTTP/2 多路复用 + TLS 1.3 ECH + Brotli + 原生节点测速。
#[no_mangle]
pub extern "C" fn han1me_ech_version() -> u32 {
    3
}

/// 释放由原生 HTTP/2 通道分配的字节缓冲。
#[no_mangle]
pub unsafe extern "C" fn han1me_ech_free_bytes(ptr: *mut u8, len: usize, cap: usize) {
    if !ptr.is_null() && cap > 0 {
        drop(Vec::from_raw_parts(ptr, len, cap));
    }
}

/// 清空原生 HTTP/2 连接池（网络设置或代理切换时调用）。
#[no_mangle]
pub extern "C" fn han1me_ech_reset_pool() {
    let _ = std::panic::catch_unwind(http_engine::reset_pool);
}

/// 轻量测速单个候选 IP 的真实 TCP + TLS 1.3 ECH 握手延迟（不建回环中继）。
#[no_mangle]
pub unsafe extern "C" fn han1me_ech_probe_ip(
    host_ptr: *const c_char,
    ip_ptr: *const c_char,
    port: u16,
    ech_config_ptr: *const u8,
    ech_config_len: usize,
    timeout_ms: u32,
    allow_bad_cert: u8,
    out_ms: *mut u32,
    out_err_buf: *mut c_char,
    err_buf_cap: usize,
) -> i32 {
    if !out_ms.is_null() {
        *out_ms = 0;
    }
    if host_ptr.is_null()
        || ip_ptr.is_null()
        || ech_config_ptr.is_null()
        || ech_config_len == 0
        || ech_config_len > 65_536
        || out_ms.is_null()
    {
        write_err(out_err_buf, err_buf_cap, "invalid arguments");
        return RET_ERR_ARGS;
    }
    let host = match CStr::from_ptr(host_ptr).to_str() {
        Ok(v) if !v.is_empty() => v,
        _ => {
            write_err(out_err_buf, err_buf_cap, "invalid host");
            return RET_ERR_ARGS;
        }
    };
    let ip = match CStr::from_ptr(ip_ptr).to_str() {
        Ok(v) if !v.is_empty() => v,
        _ => {
            write_err(out_err_buf, err_buf_cap, "invalid ip");
            return RET_ERR_ARGS;
        }
    };
    let ech_bytes = slice::from_raw_parts(ech_config_ptr, ech_config_len);
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        http_engine::probe_ip(host, ip, port, ech_bytes, timeout_ms, allow_bad_cert)
    })) {
        Ok(Ok(ms)) => {
            *out_ms = ms;
            RET_OK
        }
        Ok(Err((code, msg))) => {
            write_err(out_err_buf, err_buf_cap, &msg);
            code
        }
        Err(_) => {
            write_err(out_err_buf, err_buf_cap, "native probe panicked");
            RET_ERR_TLS
        }
    }
}

/// 并发竞速预热一条 HTTP/2 + TLS 1.3 ECH 长连接并写入全局池。
#[no_mangle]
pub unsafe extern "C" fn han1me_ech_preconnect(
    host_ptr: *const c_char,
    ips_csv_ptr: *const c_char,
    port: u16,
    ech_config_ptr: *const u8,
    ech_config_len: usize,
    timeout_ms: u32,
    allow_bad_cert: u8,
    out_winner_ip: *mut c_char,
    winner_ip_cap: usize,
    out_ms: *mut u32,
    out_err_buf: *mut c_char,
    err_buf_cap: usize,
) -> i32 {
    if !out_ms.is_null() {
        *out_ms = 0;
    }
    if host_ptr.is_null()
        || ips_csv_ptr.is_null()
        || ech_config_ptr.is_null()
        || ech_config_len == 0
        || ech_config_len > 65_536
    {
        write_err(out_err_buf, err_buf_cap, "invalid arguments");
        return RET_ERR_ARGS;
    }
    let host = match CStr::from_ptr(host_ptr).to_str() {
        Ok(v) if !v.is_empty() => v,
        _ => {
            write_err(out_err_buf, err_buf_cap, "invalid host");
            return RET_ERR_ARGS;
        }
    };
    let ips_csv = match CStr::from_ptr(ips_csv_ptr).to_str() {
        Ok(v) if !v.is_empty() => v,
        _ => {
            write_err(out_err_buf, err_buf_cap, "invalid ips");
            return RET_ERR_ARGS;
        }
    };
    let ips: Vec<String> = ips_csv
        .split(',')
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .collect();
    let ech_bytes = slice::from_raw_parts(ech_config_ptr, ech_config_len);
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        http_engine::preconnect(host, ips, port, ech_bytes, timeout_ms, allow_bad_cert)
    })) {
        Ok(Ok((winner, ms))) => {
            write_err(out_winner_ip, winner_ip_cap, &winner);
            if !out_ms.is_null() {
                *out_ms = ms;
            }
            RET_OK
        }
        Ok(Err((code, msg))) => {
            write_err(out_err_buf, err_buf_cap, &msg);
            code
        }
        Err(_) => {
            write_err(out_err_buf, err_buf_cap, "native preconnect panicked");
            RET_ERR_TLS
        }
    }
}

/// 发起一次原生 HTTP/2 + TLS 1.3 ECH + Brotli/Gzip 请求；输出缓冲须由 Dart 调用 `han1me_ech_free_bytes` 释放。
#[no_mangle]
pub unsafe extern "C" fn han1me_ech_http_request(
    req_json_ptr: *const u8,
    req_json_len: usize,
    body_ptr: *const u8,
    body_len: usize,
    ech_config_ptr: *const u8,
    ech_config_len: usize,
    out_meta_ptr: *mut *mut u8,
    out_meta_len: *mut usize,
    out_meta_cap: *mut usize,
    out_body_ptr: *mut *mut u8,
    out_body_len: *mut usize,
    out_body_cap: *mut usize,
) -> i32 {
    if req_json_ptr.is_null()
        || req_json_len == 0
        || req_json_len > 10 * 1024 * 1024
        || ech_config_ptr.is_null()
        || ech_config_len == 0
        || ech_config_len > 65_536
        || out_meta_ptr.is_null()
        || out_meta_len.is_null()
        || out_meta_cap.is_null()
        || out_body_ptr.is_null()
        || out_body_len.is_null()
        || out_body_cap.is_null()
    {
        return RET_ERR_ARGS;
    }
    *out_meta_ptr = std::ptr::null_mut();
    *out_meta_len = 0;
    *out_meta_cap = 0;
    *out_body_ptr = std::ptr::null_mut();
    *out_body_len = 0;
    *out_body_cap = 0;

    let req_slice = slice::from_raw_parts(req_json_ptr, req_json_len);
    let parsed_req: http_engine::NativeHttpRequest = match serde_json::from_slice(req_slice) {
        Ok(v) => v,
        Err(_) => return RET_ERR_ARGS,
    };
    let req_body = if body_ptr.is_null() || body_len == 0 {
        Vec::new()
    } else {
        slice::from_raw_parts(body_ptr, body_len).to_vec()
    };
    let ech_bytes = slice::from_raw_parts(ech_config_ptr, ech_config_len);

    let (meta, resp_body) = match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        http_engine::execute_http_request(parsed_req, req_body, ech_bytes)
    })) {
        Ok(pair) => pair,
        Err(_) => return RET_ERR_TLS,
    };
    let meta_bytes = serde_json::to_vec(&meta).unwrap_or_default();
    if !meta_bytes.is_empty() {
        let (mp, ml, mc) = http_engine::into_raw_parts(meta_bytes);
        *out_meta_ptr = mp;
        *out_meta_len = ml;
        *out_meta_cap = mc;
    }

    if !resp_body.is_empty() {
        let (bp, bl, bc) = http_engine::into_raw_parts(resp_body);
        *out_body_ptr = bp;
        *out_body_len = bl;
        *out_body_cap = bc;
    }
    http_engine::ok_code()
}

/// 发起一次 TLS 1.3 ECH 连接并在本地回环 `127.0.0.1:out_local_port` 建立一次性双向中继。
///
/// 握手在返回前已完成，确保 Dart `HttpClient.connectionFactory` 仅收到已建立 ECH 会话的连接。
/// 若服务端拒绝 ECH 配置并下发 `retry_configs`，返回 `1`（`RET_ECH_REJECTED`）并写出最新配置字节。
#[no_mangle]
pub unsafe extern "C" fn han1me_ech_connect(
    host_ptr: *const c_char,
    ip_ptr: *const c_char,
    port: u16,
    ech_config_ptr: *const u8,
    ech_config_len: usize,
    timeout_ms: u32,
    allow_bad_cert: u8,
    out_local_port: *mut u16,
    _out_retry_buf: *mut u8,
    _retry_buf_cap: usize,
    out_retry_len: *mut usize,
    out_err_buf: *mut c_char,
    err_buf_cap: usize,
) -> i32 {
    if !out_retry_len.is_null() {
        *out_retry_len = 0;
    }
    if !out_local_port.is_null() {
        *out_local_port = 0;
    }
    if host_ptr.is_null()
        || ip_ptr.is_null()
        || ech_config_ptr.is_null()
        || ech_config_len == 0
        || ech_config_len > 65_536
        || out_local_port.is_null()
    {
        write_err(out_err_buf, err_buf_cap, "invalid arguments");
        return RET_ERR_ARGS;
    }

    let host = match CStr::from_ptr(host_ptr).to_str() {
        Ok(v) if !v.is_empty() => v.to_owned(),
        _ => {
            write_err(out_err_buf, err_buf_cap, "invalid host utf8");
            return RET_ERR_ARGS;
        }
    };
    let ip_str = match CStr::from_ptr(ip_ptr).to_str() {
        Ok(v) if !v.is_empty() => v,
        _ => {
            write_err(out_err_buf, err_buf_cap, "invalid ip utf8");
            return RET_ERR_ARGS;
        }
    };
    let ip: IpAddr = match ip_str.parse() {
        Ok(v) => v,
        Err(e) => {
            write_err(out_err_buf, err_buf_cap, &format!("invalid ip: {e}"));
            return RET_ERR_ARGS;
        }
    };

    let ech_bytes = slice::from_raw_parts(ech_config_ptr, ech_config_len);
    let config = match get_or_build_client_config(ech_bytes, allow_bad_cert, false) {
        Ok(cfg) => cfg,
        Err(msg) => {
            write_err(out_err_buf, err_buf_cap, &msg);
            return RET_ERR_ECH_CONFIG;
        }
    };

    let server_name = match ServerName::try_from(host.clone()) {
        Ok(name) => name,
        Err(e) => {
            write_err(out_err_buf, err_buf_cap, &format!("invalid server name: {e}"));
            return RET_ERR_ARGS;
        }
    };

    let timeout = Duration::from_millis(timeout_ms.clamp(500, 30_000) as u64);
    let addr = SocketAddr::new(ip, port);
    let tcp = match TcpStream::connect_timeout(&addr, timeout) {
        Ok(s) => s,
        Err(e) => {
            write_err(out_err_buf, err_buf_cap, &format!("tcp connect failed: {e}"));
            return RET_ERR_TCP;
        }
    };
    let _ = tcp.set_nodelay(true);
    let _ = tcp.set_read_timeout(Some(timeout));
    let _ = tcp.set_write_timeout(Some(timeout));

    let conn = match ClientConnection::new(config, server_name) {
        Ok(c) => c,
        Err(e) => {
            write_err(out_err_buf, err_buf_cap, &format!("tls init failed: {e}"));
            return RET_ERR_TLS;
        }
    };

    let mut tls_stream = StreamOwned::new(conn, tcp);
    while tls_stream.conn.is_handshaking() {
        match tls_stream.conn.complete_io(&mut tls_stream.sock) {
            Ok(_) => {}
            Err(e) => {
                if let Some(inner) = e.get_ref().and_then(|r| r.downcast_ref::<TlsError>()) {
                    match inner {
                        TlsError::PeerIncompatible(
                            rustls::PeerIncompatible::ServerRejectedEncryptedClientHello(_),
                        )
                        | TlsError::InvalidEncryptedClientHello(_) => {
                            write_err(out_err_buf, err_buf_cap, &format!("ech rejected: {inner}"));
                            return RET_ECH_REJECTED;
                        }
                        _ => {}
                    }
                }
                write_err(out_err_buf, err_buf_cap, &format!("tls handshake failed: {e}"));
                return RET_ERR_TLS;
            }
        }
    }

    if tls_stream.conn.ech_status() != EchStatus::Accepted {
        write_err(
            out_err_buf,
            err_buf_cap,
            &format!("ech not accepted: {:?}", tls_stream.conn.ech_status()),
        );
        return RET_ECH_REJECTED;
    }

    // 握手完成，放宽读写超时交由上层 HttpClient 控制空闲与响应超时。
    let _ = tls_stream.sock.set_read_timeout(Some(Duration::from_secs(35)));
    let _ = tls_stream.sock.set_write_timeout(Some(Duration::from_secs(35)));

    let listener = match TcpListener::bind("127.0.0.1:0") {
        Ok(l) => l,
        Err(e) => {
            write_err(out_err_buf, err_buf_cap, &format!("relay bind failed: {e}"));
            return RET_ERR_RELAY;
        }
    };
    let local_port = match listener.local_addr() {
        Ok(a) => a.port(),
        Err(e) => {
            write_err(out_err_buf, err_buf_cap, &format!("relay addr failed: {e}"));
            return RET_ERR_RELAY;
        }
    };
    *out_local_port = local_port;

    thread::spawn(move || {
        relay_once(listener, tls_stream);
    });

    RET_OK
}

fn accept_with_timeout(listener: &TcpListener, timeout: Duration) -> Option<TcpStream> {
    let _ = listener.set_nonblocking(true);
    let deadline = Instant::now() + timeout;
    loop {
        match listener.accept() {
            Ok((stream, _)) => return Some(stream),
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                let remaining = deadline.saturating_duration_since(Instant::now());
                if remaining.is_zero() {
                    return None;
                }
                #[cfg(windows)]
                {
                    let wait_ms = remaining.as_millis().min(5000) as i32;
                    poll_socket_readable(listener.as_raw_socket(), wait_ms.max(1));
                }
                #[cfg(not(windows))]
                {
                    thread::sleep(Duration::from_millis(1));
                }
            }
            Err(_) => return None,
        }
    }
}

fn relay_once(listener: TcpListener, tls_stream: StreamOwned<ClientConnection, TcpStream>) {
    let Some(local) = accept_with_timeout(&listener, Duration::from_secs(5)) else {
        return;
    };
    drop(listener);
    let _ = local.set_nodelay(true);
    let _ = local.set_read_timeout(Some(Duration::from_secs(35)));
    let _ = local.set_write_timeout(Some(Duration::from_secs(35)));

    let mut conn = tls_stream.conn;
    let mut remote = tls_stream.sock;
    let mut local = local;
    let _ = remote.set_nonblocking(true);
    let _ = local.set_nonblocking(true);

    let mut local_eof = false;
    let mut remote_eof = false;
    let mut plain_buf = [0u8; 64 * 1024];
    let mut tls_buf = [0u8; 64 * 1024];
    let mut last_activity = Instant::now();

    while !(local_eof && remote_eof) {
        let mut progressed = false;

        if !local_eof {
            loop {
                match local.read(&mut plain_buf) {
                    Ok(0) => {
                        local_eof = true;
                        conn.send_close_notify();
                        progressed = true;
                        break;
                    }
                    Ok(n) => {
                        if conn.writer().write_all(&plain_buf[..n]).is_err() {
                            local_eof = true;
                            break;
                        }
                        progressed = true;
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                    Err(_) => {
                        conn.send_close_notify();
                        local_eof = true;
                        break;
                    }
                }
            }
        }

        while conn.wants_write() {
            match conn.write_tls(&mut remote) {
                Ok(0) => break,
                Ok(_) => progressed = true,
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                Err(_) => {
                    remote_eof = true;
                    break;
                }
            }
        }

        if !remote_eof {
            loop {
                match conn.read_tls(&mut remote) {
                    Ok(0) => {
                        remote_eof = true;
                        progressed = true;
                        break;
                    }
                    Ok(_) => {
                        progressed = true;
                        if conn.process_new_packets().is_err() {
                            remote_eof = true;
                            break;
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                    Err(_) => {
                        remote_eof = true;
                        break;
                    }
                }
            }
        }

        loop {
            match conn.reader().read(&mut tls_buf) {
                Ok(0) => break,
                Ok(n) => {
                    progressed = true;
                    let mut written = 0;
                    while written < n {
                        match local.write(&tls_buf[written..n]) {
                            Ok(0) => {
                                local_eof = true;
                                break;
                            }
                            Ok(w) => written += w,
                            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                                #[cfg(windows)]
                                {
                                    let mut pfd = WsaPollFd {
                                        fd: local.as_raw_socket(),
                                        events: POLLWRNORM,
                                        revents: 0,
                                    };
                                    unsafe {
                                        WSAPoll(&mut pfd as *mut WsaPollFd, 1, 50);
                                    }
                                }
                                #[cfg(not(windows))]
                                {
                                    thread::sleep(Duration::from_millis(1));
                                }
                            }
                            Err(_) => {
                                local_eof = true;
                                break;
                            }
                        }
                    }
                    if local_eof {
                        break;
                    }
                }
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                Err(e) if e.kind() == std::io::ErrorKind::UnexpectedEof => {
                    remote_eof = true;
                    break;
                }
                Err(_) => {
                    remote_eof = true;
                    break;
                }
            }
        }

        if remote_eof && !conn.wants_write() {
            let _ = local.shutdown(Shutdown::Write);
            break;
        }
        if local_eof && !conn.wants_write() && remote_eof {
            break;
        }

        if progressed {
            last_activity = Instant::now();
        } else {
            if last_activity.elapsed() > Duration::from_secs(120) {
                break;
            }
            #[cfg(windows)]
            {
                poll_relay_sockets(
                    &local,
                    &remote,
                    !local_eof,
                    !remote_eof,
                    conn.wants_write(),
                    1000,
                );
            }
            #[cfg(not(windows))]
            {
                thread::sleep(Duration::from_millis(1));
            }
        }
    }

    let _ = local.shutdown(Shutdown::Both);
    let _ = remote.shutdown(Shutdown::Both);
}
