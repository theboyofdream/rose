//! The GitHub releases platform (docs/src-layout.md): the distribution
//! channel bun and deno are fetched through. Node comes from nodejs.org
//! instead, so its URL logic lives in `runtimes/node/`.
//!
//! Uses the public releases API (paginated). Caching and stale fallback are
//! the runtime index layer's job (`runtimes/index_cache.rs`).

use serde::Deserialize;

use crate::common::errors::{Code, Error, Result};
use crate::common::net::fetch_json;
use crate::constants;
use crate::intl::Key;
use crate::tf;

#[derive(Deserialize)]
struct GhRelease {
    tag_name: String,
    #[serde(default)]
    draft: bool,
    #[serde(default)]
    prerelease: bool,
    #[serde(default)]
    published_at: String,
}

/// A stable release: version without tag prefix, plus its publish date.
pub struct Release {
    pub version: String,
    pub date: String,
}

/// Fetches stable releases of `repo`, stripping `tag_prefix` from tags
/// ("bun-v1.4.4" -> "1.4.4" with prefix "bun-v", "v2.9.8" -> "2.9.8" with "v").
pub fn fetch_releases(repo: &str, tag_prefix: &str) -> Result<Vec<Release>> {
    let url = format!("{}/repos/{repo}/releases?per_page=100", constants::GITHUB_API);
    let mut all: Vec<Release> = Vec::new();
    for page in 1..=3 {
        let mut releases: Vec<GhRelease> =
            fetch_json(&format!("{url}&page={page}"), Code::Network).map_err(add_rate_limit_hint)?;
        let got = releases.len();
        for r in releases.drain(..) {
            if r.draft || r.prerelease {
                continue;
            }
            let Some(version) = r.tag_name.strip_prefix(tag_prefix) else {
                continue;
            };
            if crate::runtimes::spec::parse_version(version).is_none() {
                continue; // skip non semver tags
            }
            all.push(Release {
                version: version.to_string(),
                date: r.published_at.chars().take(10).collect(),
            });
        }
        if got < 100 {
            break;
        }
    }
    if all.is_empty() {
        return Err(Error::new(Code::Network, tf!(Key::GhNoReleases, repo = repo))
            .help(crate::intl::t(Key::NetHelpProxy)));
    }
    Ok(all)
}

fn add_rate_limit_hint(e: Error) -> Error {
    e.help(crate::intl::t(Key::GhRateHelp))
        .help(crate::intl::t(Key::GhTokenHelp))
}
