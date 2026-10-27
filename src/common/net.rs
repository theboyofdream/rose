//! HTTP plumbing (docs/src-layout.md `common/net`): agent with proxy support,
//! streaming download with progress, text/json fetch.

use std::io::Read;
use std::path::Path;
use std::time::Duration;

use crate::common::errors::{Code, Error, Result};
use crate::common::paths;
use crate::constants;
use crate::intl::Key;
use crate::tf;

fn agent() -> ureq::Agent {
    let mut b =
        ureq::AgentBuilder::new().timeout_connect(Duration::from_secs(constants::CONNECT_TIMEOUT_SECS));
    if let Some(p) = system_proxy() {
        b = b.proxy(p);
    }
    b.build()
}

/// Reads the usual proxy env vars (ureq 2 doesn't do it automatically).
fn system_proxy() -> Option<ureq::Proxy> {
    for var in constants::PROXY_VARS {
        if let Ok(v) = std::env::var(var) {
            if !v.is_empty() {
                if let Ok(p) = ureq::Proxy::new(&v) {
                    return Some(p);
                }
            }
        }
    }
    None
}

fn get(url: &str) -> std::io::Result<ureq::Response> {
    agent()
        .get(url)
        .set("User-Agent", constants::USER_AGENT)
        .call()
        .map_err(|e| std::io::Error::other(format!("{e}")))
}

fn err_net(code: Code, what: Key, url: &str, src: impl std::fmt::Display) -> Error {
    Error::new(code, tf!(what, url = url))
        .detail(src.to_string())
        .help(crate::intl::t(Key::NetHelpProxy))
        .help(crate::intl::t(Key::NetHelpMirror))
}

/// Streaming download with progress to `dest`.
pub fn download_to(url: &str, dest: &Path) -> Result<()> {
    paths::ensure_dir(dest.parent().unwrap_or(Path::new(".")))?;
    let resp = get(url).map_err(|e| err_net(Code::DownloadFailed, Key::NetDownloadFailed, url, e))?;
    let total = resp.header("Content-Length").and_then(|v| v.parse::<u64>().ok());
    let mut reader = resp.into_reader();
    let mut file = std::fs::File::create(dest).map_err(|e| {
        Error::new(Code::Store, tf!(Key::NetCreate, path = dest.display())).detail(e.to_string())
    })?;
    if let Some(total) = total {
        eprintln!(
            "{}",
            tf!(
                Key::NetDownloading,
                name = dest.file_name().unwrap_or_default().to_string_lossy(),
                mb = format!("{:.1}", total as f64 / 1e6)
            )
        );
    }
    std::io::copy(&mut reader, &mut file).map_err(|e| {
        let _ = std::fs::remove_file(dest); // drop partial download
        err_net(Code::DownloadFailed, Key::NetDownloadInterrupted, url, e)
    })?;
    Ok(())
}

pub fn fetch_text(url: &str) -> Result<String> {
    let resp = get(url).map_err(|e| err_net(Code::Network, Key::NetRequestFailed, url, e))?;
    let mut body = Vec::new();
    resp.into_reader()
        .read_to_end(&mut body)
        .map_err(|e| err_net(Code::Network, Key::NetReadFailed, url, e))?;
    Ok(String::from_utf8_lossy(&body).into_owned())
}

pub fn fetch_json<T: serde::de::DeserializeOwned>(url: &str, code: Code) -> Result<T> {
    let body = fetch_text(url)?;
    serde_json::from_str(&body).map_err(|e| err_net(code, Key::NetBadFormat, url, e))
}
