//! User-level config: `<ROSE_HOME>/config.toml`.
//!
//! ```toml
//! language = "en-IN"    # interface language, saved by `rose --lang`
//!
//! [defaults]           # global default version per runtime (set by `rose use`)
//! node = "20.19.0"
//!
//! [aliases]            # named aliases, nvm-style (e.g. `rose alias lts 20`)
//! lts = "20"
//! ```

use std::collections::BTreeMap;
use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::common::errors::{Code, Error, Result};
use crate::common::paths;
use crate::intl::Key;
use crate::tf;

#[derive(Debug, Default, Serialize, Deserialize)]
pub struct Config {
    /// Interface language (`en-IN`), saved by `rose --lang` and read at startup.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub language: Option<String>,
    #[serde(default)]
    pub defaults: BTreeMap<String, String>,
    #[serde(default)]
    pub aliases: BTreeMap<String, String>,
}

impl Config {
    /// Loads config; missing or unparsable file yields an empty config
    /// (a corrupted config must not brick the CLI - resolution falls back to
    /// "no default", and `rose doctor` will surface the corruption).
    pub fn load() -> Config {
        Self::load_from(&paths::config_path()).unwrap_or_default()
    }

    pub fn load_from(path: &Path) -> Option<Config> {
        let s = std::fs::read_to_string(path).ok()?;
        toml::from_str(&s).ok()
    }

    /// Atomic write: temp file in the same dir, then rename over the target.
    pub fn save(&self) -> Result<()> {
        self.save_to(&paths::config_path())
    }

    pub fn save_to(&self, path: &Path) -> Result<()> {
        paths::ensure_dir(path.parent().unwrap_or(Path::new(".")))?;
        let body = toml::to_string_pretty(self)
            .map_err(|e| Error::new(Code::Store, crate::intl::t(Key::CfgSerialize)).detail(e.to_string()))?;
        let tmp = path.with_extension("toml.tmp");
        std::fs::write(&tmp, &body).map_err(|e| {
            Error::new(Code::Store, tf!(Key::CfgWrite, path = tmp.display()))
                .detail(e.to_string())
        })?;
        std::fs::rename(&tmp, path).map_err(|e| {
            Error::new(Code::Store, tf!(Key::CfgFinalize, path = path.display()))
                .detail(e.to_string())
        })?;
        Ok(())
    }

    pub fn default_version(&self, runtime: &str) -> Option<&String> {
        self.defaults.get(runtime)
    }

    pub fn set_language(&mut self, tag: &str) {
        self.language = Some(tag.to_string());
    }

    pub fn set_default_version(&mut self, runtime: &str, version: &str) {
        self.defaults.insert(runtime.to_string(), version.to_string());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip_via_tmp_file() {
        let dir = std::env::temp_dir().join(format!("rose-cfg-test-{}", std::process::id()));
        let path = dir.join("config.toml");
        let mut cfg = Config::default();
        cfg.set_language("en-IN");
        cfg.set_default_version("node", "20.19.0");
        cfg.aliases.insert("lts".into(), "20".into());
        cfg.save_to(&path).expect("save");

        let loaded = Config::load_from(&path).expect("load");
        assert_eq!(loaded.language.as_deref(), Some("en-IN"));
        assert_eq!(loaded.default_version("node").map(String::as_str), Some("20.19.0"));
        assert_eq!(loaded.aliases.get("lts").map(String::as_str), Some("20"));

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn missing_file_is_empty_config() {
        let cfg = Config::load_from(Path::new("Z:/definitely/not/here.toml"));
        assert!(cfg.is_none() || cfg.unwrap().defaults.is_empty());
    }
}
