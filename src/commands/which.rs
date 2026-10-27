//! `rose which <tool>` - absolute path that would be executed for a tool.

use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::runtimes::Runtime;
use crate::tf;

pub(crate) fn run(tool: &str) -> Result<()> {
    let rt = Runtime::ALL
        .into_iter()
        .find(|rt| rt.tools().contains(&tool))
        .ok_or_else(|| {
            // derive the managed tool list from the runtime model - no
            // hardcoded names here
            let tools: Vec<&str> =
                Runtime::ALL.iter().flat_map(|r| r.tools().iter().copied()).collect();
            Error::new(Code::InvalidSpec, tf!(Key::WhichUnknown, tool = tool))
                .detail(tf!(Key::WhichToolSet, tools = tools.join(", ")))
        })?;
    let cfg = config::Config::load();
    let v = cfg.default_version(rt.as_str()).ok_or_else(|| {
        Error::new(Code::NotInstalled, tf!(Key::SelNoDefault, rt = rt.as_str()))
            .help(tf!(Key::WhichNoDefaultHelp, rt = rt.as_str()))
    })?;
    let p = rt.tool_path(&v, tool);
    if !p.exists() {
        return Err(Error::new(
            Code::NotInstalled,
            tf!(Key::RtNotInstalled, rt = rt.as_str(), version = v),
        )
        .help(tf!(Key::InstallItHelp, rt = rt.as_str(), version = v)));
    }
    println!("{}", p.display());
    Ok(())
}
