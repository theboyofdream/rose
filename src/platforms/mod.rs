//! Platform facts (docs/src-layout.md): OS/arch tokens used to build distro
//! asset names, executable suffixes. Detection is COMPILE-TIME only via
//! `cfg` - each supported OS has one sibling module. Linux distros (debian,
//! rhel, arch) are deliberately not distinguished.

#[cfg(target_os = "windows")]
mod win32;
#[cfg(target_os = "windows")]
pub use win32::*;

#[cfg(target_os = "macos")]
mod darwin;
#[cfg(target_os = "macos")]
pub use darwin::*;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "linux")]
pub use linux::*;

#[cfg(not(any(target_os = "windows", target_os = "macos", target_os = "linux")))]
compile_error!("rose supports Windows, macOS, and Linux only");

/// The GitHub releases distribution platform (bun, deno).
pub mod github;
