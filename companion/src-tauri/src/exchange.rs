//! Exchange with the iPhone over the local network (SPEC 8.3). The companion listens for one
//! request; its QR code carries the address, a one-time token and a fresh key. The phone
//! sends its work log, the answer carries the corrections. Both are sealed with AES-256-GCM
//! under that key, which never travels over the network. Mirrors
//! WaybookPhone/Services/PCExchange.swift; both read fixtures/exchange/sealed.json.

use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Key, Nonce};
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub const PREFIX: &str = "WBX1";
/// QR chunks of the corrections, for when there is no shared network.
pub const CHUNK_PREFIX: &str = "WB1";

pub fn random<const N: usize>() -> [u8; N] {
    let mut b = [0u8; N];
    getrandom::getrandom(&mut b).expect("system random numbers");
    b
}

/// nonce (12) + ciphertext + tag (16), as CryptoKit's `SealedBox.combined`.
pub fn seal(key: &[u8; 32], plain: &[u8]) -> Vec<u8> {
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(key));
    let nonce = random::<12>();
    let mut out = nonce.to_vec();
    out.extend(cipher.encrypt(Nonce::from_slice(&nonce), plain).expect("encryption"));
    out
}

pub fn open(key: &[u8; 32], sealed: &[u8]) -> Result<Vec<u8>, String> {
    if sealed.len() < 28 {
        return Err("too short".into());
    }
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(key));
    cipher.decrypt(Nonce::from_slice(&sealed[..12]), &sealed[12..]).map_err(|_| "could not be opened with this key".into())
}

/// "WBX1 <url> <key, base64url> <token, hex>"
pub fn pair_code(url: &str, key: &[u8; 32], token: &str) -> String {
    format!("{PREFIX} {url} {} {token}", URL_SAFE_NO_PAD.encode(key))
}

/// The address other devices reach this PC at: the interface the default route uses. A UDP
/// "connect" only picks the route; nothing is sent.
pub fn local_ip() -> Option<String> {
    let s = UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("10.255.255.255:1").or_else(|_| s.connect("192.168.255.255:1")).ok()?;
    let ip = s.local_addr().ok()?.ip();
    (!ip.is_loopback() && !ip.is_unspecified()).then(|| ip.to_string())
}

/// The corrections as QR texts: base64 of the UTF-8 text in chunks,
/// "WB1:<id>:<index>:<count>:<chunk>" (index from 1).
pub fn qr_chunks(text: &str, size: usize) -> Vec<String> {
    let id: String = random::<3>().iter().map(|b| format!("{b:02x}")).collect();
    let data = STANDARD.encode(text.as_bytes());
    let parts: Vec<&str> = data.as_bytes().chunks(size.max(16)).map(|c| std::str::from_utf8(c).unwrap()).collect();
    let n = parts.len();
    parts.iter().enumerate().map(|(i, p)| format!("{CHUNK_PREFIX}:{id}:{}:{n}:{p}", i + 1)).collect()
}

pub struct Session {
    pub code: String,
    pub url: String,
    pub stop: Arc<AtomicBool>,
}

/// Starts listening on all interfaces for one exchange (ten minutes at most). `handle` gets
/// the phone's work log and returns the corrections, or an error for the phone.
pub fn start<F>(handle: F) -> Result<Session, String>
where
    F: Fn(String) -> Result<String, String> + Send + 'static,
{
    let ip = local_ip().ok_or("This PC has no network address. Is it on the same Wi-Fi as the iPhone?")?;
    let listener = TcpListener::bind("0.0.0.0:0").map_err(|e| e.to_string())?;
    listener.set_nonblocking(true).map_err(|e| e.to_string())?;
    let port = listener.local_addr().map_err(|e| e.to_string())?.port();
    let key = random::<32>();
    let token: String = random::<16>().iter().map(|b| format!("{b:02x}")).collect();
    let url = format!("http://{ip}:{port}");
    let code = pair_code(&url, &key, &token);
    let stop = Arc::new(AtomicBool::new(false));
    let stop_thread = stop.clone();
    std::thread::spawn(move || {
        let deadline = Instant::now() + Duration::from_secs(600);
        while !stop_thread.load(Ordering::Relaxed) && Instant::now() < deadline {
            match listener.accept() {
                Ok((stream, _)) => {
                    if serve(stream, &key, &token, &handle) {
                        break;
                    }
                }
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => std::thread::sleep(Duration::from_millis(150)),
                Err(_) => break,
            }
        }
    });
    Ok(Session { code, url, stop })
}

/// One HTTP request; true when the exchange went through.
fn serve<F>(mut stream: TcpStream, key: &[u8; 32], token: &str, handle: &F) -> bool
where
    F: Fn(String) -> Result<String, String>,
{
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_read_timeout(Some(Duration::from_secs(20)));
    let respond = |stream: &mut TcpStream, status: &str, body: &[u8]| {
        let head = format!(
            "HTTP/1.1 {status}\r\nContent-Type: application/octet-stream\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            body.len()
        );
        let _ = stream.write_all(head.as_bytes());
        let _ = stream.write_all(body);
        let _ = stream.flush();
    };
    let Some((method, path, headers, body)) = read_request(&mut stream) else {
        respond(&mut stream, "400 Bad Request", b"");
        return false;
    };
    let header = |name: &str| headers.iter().find(|(k, _)| k.eq_ignore_ascii_case(name)).map(|(_, v)| v.as_str());
    if method != "POST" || path != "/exchange" {
        respond(&mut stream, "404 Not Found", b"");
        return false;
    }
    if header("X-Waybook-Token") != Some(token) {
        respond(&mut stream, "403 Forbidden", b"");
        return false;
    }
    let text = match open(key, &body).ok().and_then(|p| String::from_utf8(p).ok()) {
        Some(t) => t,
        None => {
            respond(&mut stream, "400 Bad Request", b"");
            return false;
        }
    };
    match handle(text) {
        Ok(corrections) => {
            respond(&mut stream, "200 OK", &seal(key, corrections.as_bytes()));
            true
        }
        Err(message) => {
            respond(&mut stream, "422 Unprocessable Entity", &seal(key, message.as_bytes()));
            false
        }
    }
}

type Request = (String, String, Vec<(String, String)>, Vec<u8>);

fn read_request(stream: &mut TcpStream) -> Option<Request> {
    let mut buf = Vec::new();
    let mut chunk = [0u8; 8192];
    let header_end = loop {
        let n = stream.read(&mut chunk).ok()?;
        if n == 0 {
            return None;
        }
        buf.extend_from_slice(&chunk[..n]);
        if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break i;
        }
        if buf.len() > 64 * 1024 {
            return None;
        }
    };
    let head = String::from_utf8_lossy(&buf[..header_end]).to_string();
    let mut lines = head.split("\r\n");
    let mut first = lines.next()?.split(' ');
    let method = first.next()?.to_string();
    let path = first.next()?.split('?').next()?.to_string();
    let headers: Vec<(String, String)> = lines
        .filter_map(|l| l.split_once(':').map(|(k, v)| (k.trim().to_string(), v.trim().to_string())))
        .collect();
    let length: usize = headers.iter().find(|(k, _)| k.eq_ignore_ascii_case("Content-Length"))?.1.parse().ok()?;
    if length > 20 * 1024 * 1024 {
        return None;
    }
    let mut body = buf[header_end + 4..].to_vec();
    while body.len() < length {
        let n = stream.read(&mut chunk).ok()?;
        if n == 0 {
            return None;
        }
        body.extend_from_slice(&chunk[..n]);
    }
    body.truncate(length);
    Some((method, path, headers, body))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn fixture() -> Value {
        let p = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/exchange/sealed.json");
        serde_json::from_str(&std::fs::read_to_string(p).unwrap()).unwrap()
    }

    #[test]
    fn opens_what_python_sealed() {
        let f = fixture();
        let key: [u8; 32] = URL_SAFE_NO_PAD.decode(f["key"].as_str().unwrap()).unwrap().try_into().unwrap();
        let sealed = STANDARD.decode(f["sealed"].as_str().unwrap()).unwrap();
        let plain = open(&key, &sealed).unwrap();
        assert_eq!(String::from_utf8(plain).unwrap(), f["plaintext"].as_str().unwrap());
        assert!(f["pair"].as_str().unwrap().starts_with(&format!("{PREFIX} http://")));
        let mut wrong = sealed.clone();
        wrong[20] ^= 1;
        assert!(open(&key, &wrong).is_err());
    }

    #[test]
    fn chunks_reassemble() {
        let text = "# waybook log v1\n".to_string() + &"2026-12-01 09:00 note de \"Prüfstand – äöü\"\n".repeat(40);
        let chunks = qr_chunks(&text, 300);
        assert!(chunks.len() > 3);
        let joined: String = chunks.iter().map(|c| c.splitn(5, ':').nth(4).unwrap()).collect();
        assert_eq!(String::from_utf8(STANDARD.decode(joined).unwrap()).unwrap(), text);
        let n = chunks.len().to_string();
        assert!(chunks.iter().all(|c| c.split(':').nth(3) == Some(n.as_str())));
    }

    #[test]
    fn one_request_end_to_end() {
        let session = start(|log| Ok(format!("corrections for {} lines", log.lines().count()))).unwrap();
        let parts: Vec<&str> = session.code.split(' ').collect();
        let key: [u8; 32] = URL_SAFE_NO_PAD.decode(parts[2]).unwrap().try_into().unwrap();
        let addr = parts[1].trim_start_matches("http://");
        let body = seal(&key, b"line 1\nline 2\n");
        let mut s = TcpStream::connect(addr).unwrap();
        write!(s, "POST /exchange HTTP/1.1\r\nHost: x\r\nX-Waybook-Token: {}\r\nContent-Length: {}\r\n\r\n", parts[3], body.len()).unwrap();
        s.write_all(&body).unwrap();
        let mut reply = Vec::new();
        s.read_to_end(&mut reply).unwrap();
        let split = reply.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
        assert!(reply.starts_with(b"HTTP/1.1 200"));
        assert_eq!(open(&key, &reply[split + 4..]).unwrap(), b"corrections for 2 lines");
        session.stop.store(true, Ordering::Relaxed);
    }
}
