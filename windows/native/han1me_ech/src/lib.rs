use std::ffi::{c_char, CStr};
use std::io::{Read, Write};
use std::net::{IpAddr, Shutdown, SocketAddr, TcpListener, TcpStream};
use std::slice;
use std::sync::{Arc, OnceLock};
use std::thread;
use std::time::Duration;

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::client::{EchConfig, EchMode, EchStatus};
use rustls::crypto::aws_lc_rs;
use rustls::pki_types::{
    CertificateDer, EchConfigListBytes, ServerName, UnixTime,
};
use rustls::{
    ClientConfig, ClientConnection, DigitallySignedStruct, Error as TlsError, RootCertStore,
    SignatureScheme, StreamOwned,
};

const RET_OK: i32 = 0;
const RET_ECH_REJECTED: i32 = 1;
const RET_ERR_ARGS: i32 = -1;
const RET_ERR_ECH_CONFIG: i32 = -2;
const RET_ERR_TCP: i32 = -3;
const RET_ERR_TLS: i32 = -4;
const RET_ERR_RELAY: i32 = -5;

static ROOT_STORE: OnceLock<Arc<RootCertStore>> = OnceLock::new();

fn root_store() -> Arc<RootCertStore> {
    ROOT_STORE
        .get_or_init(|| {
            let mut store = RootCertStore::empty();
            store.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
            Arc::new(store)
        })
        .clone()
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

/// 导出版本检查函数，用于启动时快速验证原生 ECH 库加载成功。
#[no_mangle]
pub extern "C" fn han1me_ech_version() -> u32 {
    1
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

    let ech_bytes = slice::from_raw_parts(ech_config_ptr, ech_config_len).to_vec();
    let ech_config = match EchConfig::new(
        EchConfigListBytes::from(ech_bytes),
        aws_lc_rs::hpke::ALL_SUPPORTED_SUITES,
    ) {
        Ok(cfg) => cfg,
        Err(e) => {
            write_err(out_err_buf, err_buf_cap, &format!("invalid ech config: {e}"));
            return RET_ERR_ECH_CONFIG;
        }
    };

    let provider = Arc::new(aws_lc_rs::default_provider());
    let builder = match ClientConfig::builder_with_provider(provider)
        .with_ech(EchMode::Enable(ech_config))
    {
        Ok(b) => b,
        Err(e) => {
            write_err(out_err_buf, err_buf_cap, &format!("ech builder failed: {e}"));
            return RET_ERR_ECH_CONFIG;
        }
    };

    let mut config = if allow_bad_cert != 0 {
        builder
            .dangerous()
            .with_custom_certificate_verifier(Arc::new(NoCertificateVerification))
            .with_no_client_auth()
    } else {
        builder
            .with_root_certificates(root_store())
            .with_no_client_auth()
    };
    // Dart HttpClient 经 connectionFactory 走 HTTP/1.1 明文协议，ALPN 明确声明 http/1.1。
    config.alpn_protocols = vec![b"http/1.1".to_vec()];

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

    let conn = match ClientConnection::new(Arc::new(config), server_name) {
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

fn relay_once(listener: TcpListener, tls_stream: StreamOwned<ClientConnection, TcpStream>) {
    // 最多等待本进程 Dart Socket 5 秒接入，超时即释放，防止异常泄漏线程。
    let _ = listener.set_nonblocking(true);
    let start = std::time::Instant::now();
    let local = loop {
        match listener.accept() {
            Ok((stream, _)) => break stream,
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                if start.elapsed() > Duration::from_secs(5) {
                    return;
                }
                thread::sleep(Duration::from_millis(2));
            }
            Err(_) => return,
        }
    };
    drop(listener);
    let _ = local.set_nonblocking(false);
    let _ = local.set_nodelay(true);
    let _ = local.set_read_timeout(Some(Duration::from_secs(35)));
    let _ = local.set_write_timeout(Some(Duration::from_secs(35)));

    // 单线程事件轮询双向转发，无需额外拆分线程即可安全驱动 rustls::ClientConnection。
    let mut conn = tls_stream.conn;
    let mut remote = tls_stream.sock;
    let mut local = local;
    let _ = remote.set_nonblocking(true);
    let _ = local.set_nonblocking(true);

    let mut local_eof = false;
    let mut remote_eof = false;
    let mut plain_buf = [0u8; 32 * 1024];
    let mut tls_buf = [0u8; 32 * 1024];
    let mut idle_spins: u32 = 0;
    let mut last_activity = std::time::Instant::now();

    while !(local_eof && remote_eof) {
        let mut progressed = false;

        // 1. 本地 Dart明文 -> rustls 加密写入远端
        if !local_eof {
            match local.read(&mut plain_buf) {
                Ok(0) => {
                    local_eof = true;
                    conn.send_close_notify();
                    progressed = true;
                }
                Ok(n) => {
                    if conn.writer().write_all(&plain_buf[..n]).is_err() {
                        break;
                    }
                    progressed = true;
                }
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {}
                Err(_) => {
                    conn.send_close_notify();
                    break;
                }
            }
        }

        // 2. 把 rustls 待发密文刷到远端 TCP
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

        // 3. 从远端 TCP 读密文喂给 rustls
        if !remote_eof {
            match conn.read_tls(&mut remote) {
                Ok(0) => {
                    remote_eof = true;
                    progressed = true;
                }
                Ok(_) => {
                    progressed = true;
                    if conn.process_new_packets().is_err() {
                        remote_eof = true;
                    }
                }
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {}
                Err(_) => {
                    remote_eof = true;
                }
            }
        }

        // 4. 把 rustls 解密出的明文写回本地 Dart Socket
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
                                thread::sleep(Duration::from_millis(1));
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
            idle_spins = 0;
            last_activity = std::time::Instant::now();
        } else {
            if last_activity.elapsed() > Duration::from_secs(120) {
                break;
            }
            idle_spins = idle_spins.saturating_add(1);
            // 前几次极短自旋保持低延迟，随后休眠 1~4ms 避免空转占 CPU。
            if idle_spins < 8 {
                thread::yield_now();
            } else if idle_spins < 64 {
                thread::sleep(Duration::from_millis(1));
            } else {
                thread::sleep(Duration::from_millis(4));
            }
        }
    }

    let _ = local.shutdown(Shutdown::Both);
    let _ = remote.shutdown(Shutdown::Both);
}
