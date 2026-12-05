//! The local test server the fixture tests share: it answers a fixture folder's `server/routes.json`. The
//! transport applies the app's URL guard first (no loopback, private addresses or other schemes), then sends the
//! request to the test server as a proxy request (absolute URL as the request target), so every provider request
//! crosses a real socket.

#![allow(dead_code)]

use std::{
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};

use serde_json::Value;
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
};
use yorin_net::{NetError, Request, Response};
use yorin_nuvio::{BoxFuture, HostEnv, Transport};

/// `contracts/fixtures/<name>` in the monorepo.
pub fn fixtures(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../contracts/fixtures")
        .join(name)
}

pub fn read_json(path: &Path) -> Value {
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

// MARK: the local test server

struct Route {
    method: String,
    url: String,
    require: Vec<(String, String)>,
    content_type: String,
    body: Vec<u8>,
}

fn routes(dir: &Path) -> Vec<Route> {
    let dir = dir.join("server");
    let v = read_json(&dir.join("routes.json"));
    v["routes"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| Route {
            method: r["method"].as_str().unwrap().into(),
            url: r["url"].as_str().unwrap().into(),
            require: r["requireHeaders"]
                .as_object()
                .map(|m| {
                    m.iter()
                        .map(|(k, v)| (k.to_ascii_lowercase(), v.as_str().unwrap().to_string()))
                        .collect()
                })
                .unwrap_or_default(),
            content_type: r["contentType"].as_str().unwrap().into(),
            body: std::fs::read(dir.join(r["file"].as_str().unwrap())).unwrap(),
        })
        .collect()
}

async fn serve(listener: TcpListener, routes: Arc<Vec<Route>>) {
    loop {
        let Ok((mut socket, _)) = listener.accept().await else {
            return;
        };
        let routes = routes.clone();
        tokio::spawn(async move {
            let mut buf = vec![];
            let mut chunk = [0u8; 4096];
            let head_end = loop {
                let Ok(n) = socket.read(&mut chunk).await else { return };
                if n == 0 {
                    return;
                }
                buf.extend_from_slice(&chunk[..n]);
                if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                    break i;
                }
            };
            let head = String::from_utf8_lossy(&buf[..head_end]).to_string();
            let mut lines = head.split("\r\n");
            let mut first = lines.next().unwrap_or_default().split(' ');
            let method = first.next().unwrap_or_default().to_string();
            let target = first.next().unwrap_or_default().to_string();
            let headers: Vec<(String, String)> = lines
                .filter_map(|l| l.split_once(':'))
                .map(|(k, v)| (k.trim().to_ascii_lowercase(), v.trim().to_string()))
                .collect();
            let found = routes.iter().find(|r| r.method == method && r.url == target);
            let (status, content_type, body) = match found {
                Some(r)
                    if r.require
                        .iter()
                        .all(|(k, v)| headers.iter().any(|(hk, hv)| hk == k && hv == v)) =>
                {
                    (200, r.content_type.as_str(), r.body.clone())
                }
                Some(_) => (403, "text/plain", b"missing header".to_vec()),
                None => (404, "text/plain", vec![]),
            };
            let reason = match status {
                200 => "OK",
                403 => "Forbidden",
                _ => "Not Found",
            };
            let head = format!(
                "HTTP/1.1 {status} {reason}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                body.len()
            );
            let _ = socket.write_all(head.as_bytes()).await;
            let _ = socket.write_all(&body).await;
            let _ = socket.shutdown().await;
        });
    }
}

/// The app's guard, then the test server.
pub struct ServerTransport {
    addr: std::net::SocketAddr,
    pub log: Arc<std::sync::Mutex<Vec<String>>>,
}

impl Transport for ServerTransport {
    fn send(&self, request: Request) -> BoxFuture<Result<Response, NetError>> {
        let addr = self.addr;
        let log = self.log.clone();
        Box::pin(async move {
            let url = url::Url::parse(&request.url).map_err(|_| NetError::InvalidUrl(request.url.clone()))?;
            yorin_net::guard::check_url(&url)?;
            log.lock().unwrap().push(request.url.clone());
            let mut stream = TcpStream::connect(addr)
                .await
                .map_err(|e| NetError::Network(e.to_string()))?;
            let mut head = format!(
                "{} {} HTTP/1.1\r\nHost: {}\r\n",
                request.method,
                request.url,
                url.host_str().unwrap()
            );
            for (k, v) in &request.headers {
                head.push_str(&format!("{k}: {v}\r\n"));
            }
            head.push_str("Connection: close\r\n\r\n");
            stream
                .write_all(head.as_bytes())
                .await
                .map_err(|e| NetError::Network(e.to_string()))?;
            let mut raw = vec![];
            stream
                .read_to_end(&mut raw)
                .await
                .map_err(|e| NetError::Network(e.to_string()))?;
            let end = raw.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
            let head = String::from_utf8_lossy(&raw[..end]).to_string();
            let mut lines = head.split("\r\n");
            let status: u16 = lines.next().unwrap().split(' ').nth(1).unwrap().parse().unwrap();
            let headers = lines
                .filter_map(|l| l.split_once(':'))
                .map(|(k, v)| (k.trim().to_ascii_lowercase(), v.trim().to_string()))
                .collect();
            Ok(Response {
                status,
                url: request.url.clone(),
                headers,
                set_cookie: vec![],
                body: raw[end + 4..].to_vec().into(),
            })
        })
    }
}

/// A test server for `contracts/fixtures/<name>` and a host whose provider time limit is the cases' `providerTimeoutMs`.
pub async fn start(name: &str) -> (HostEnv, Arc<ServerTransport>) {
    let dir = fixtures(name);
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(serve(listener, Arc::new(routes(&dir))));
    let transport = Arc::new(ServerTransport {
        addr,
        log: Default::default(),
    });
    let mut env = HostEnv::new(transport.clone(), tokio::runtime::Handle::current());
    let cases = read_json(&dir.join("cases.json"));
    env.limits.provider_timeout = Duration::from_millis(cases["providerTimeoutMs"].as_u64().unwrap());
    env.limits.overall_timeout = Duration::from_secs(5);
    (env, transport)
}

/// A GET through the guarded transport: (status, body).
pub async fn fetch(transport: &Arc<ServerTransport>, url: &str) -> (u16, Vec<u8>) {
    let response = transport.send(Request::get(url)).await.unwrap();
    (response.status, response.body.to_vec())
}
