//! `rose pin` / `rose unpin` - write the selected version into the project's
//! own config with explicit consent (docs/ARCHITECTURE.md 6.1).
//!
//! Pin resolves every spec first, builds all edits in memory, prints the exact
//! diff, and writes only after `--yes` or an interactive `y`. `--dry-run` stops
//! before the prompt. Unpin removes only exact pins and refuses ambiguous files
//! instead of guessing.

use std::collections::{BTreeMap, BTreeSet};
use std::io::{IsTerminal, Write};
use std::path::{Path, PathBuf};

use super::plan;
use crate::common::errors::{Code, Error, Result};
use crate::common::json_edit::JsonDoc;
use crate::common::paths;
use crate::intl::{t, Key};
use crate::runtimes::selection::{
    resolve_prefer_installed, resolve_prefer_installed_read_only,
};
use crate::runtimes::spec::{self, Spec, TargetSpec};
use crate::runtimes::Runtime;
use crate::tf;

// ---------------------------------------------------------------- model

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum FileKind {
    Nvmrc,
    NodeVersion,
    BunVersion,
    DenoVersion,
    ToolVersions,
    PackageJson,
}

impl FileKind {
    fn from_name(name: &str) -> Option<FileKind> {
        match name {
            ".nvmrc" => Some(FileKind::Nvmrc),
            ".node-version" => Some(FileKind::NodeVersion),
            ".bun-version" => Some(FileKind::BunVersion),
            ".deno-version" => Some(FileKind::DenoVersion),
            ".tool-versions" => Some(FileKind::ToolVersions),
            "package.json" => Some(FileKind::PackageJson),
            _ => None,
        }
    }

    fn file_name(self) -> &'static str {
        match self {
            FileKind::Nvmrc => ".nvmrc",
            FileKind::NodeVersion => ".node-version",
            FileKind::BunVersion => ".bun-version",
            FileKind::DenoVersion => ".deno-version",
            FileKind::ToolVersions => ".tool-versions",
            FileKind::PackageJson => "package.json",
        }
    }

    fn is_rc(self) -> bool {
        matches!(
            self,
            FileKind::Nvmrc
                | FileKind::NodeVersion
                | FileKind::BunVersion
                | FileKind::DenoVersion
        )
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PinKind {
    Runtime(Runtime),
    PackageManager,
}

#[derive(Debug, Clone)]
enum PinSpec {
    Runtime { target: TargetSpec, shown: String },
    Pm { name: String, version: String, shown: String },
}

impl PinSpec {
    fn name(&self) -> &str {
        match self {
            PinSpec::Runtime { target, .. } => target.runtime.as_str(),
            PinSpec::Pm { name, .. } => name,
        }
    }
}

#[derive(Debug, Clone)]
struct ResolvedPin {
    name: String,
    version: String,
    shown: String,
    kind: PinKind,
}

#[derive(Debug, Clone)]
struct UnpinTarget {
    name: String,
    kind: PinKind,
    expected: Option<String>,
    shown: String,
}

#[derive(Debug, Clone)]
struct Destination {
    path: PathBuf,
    kind: FileKind,
}

#[derive(Debug, Clone)]
struct Change {
    name: String,
    version: String,
    path: PathBuf,
    field: String,
    old: Option<String>,
    new: Option<String>,
}

#[derive(Debug, Clone)]
struct FileChange {
    path: PathBuf,
    original: Option<String>,
    text: String,
}

struct WorkingFile {
    path: PathBuf,
    kind: FileKind,
    original: Option<String>,
    text: String,
}

impl WorkingFile {
    fn load(path: PathBuf, kind: FileKind) -> Result<WorkingFile> {
        let original = match std::fs::read_to_string(&path) {
            Ok(s) => Some(s),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
            Err(e) => {
                return Err(Error::new(
                    Code::Store,
                    tf!(Key::PinRead, path = path.display()),
                )
                .detail(e.to_string()))
            }
        };
        let text = match &original {
            Some(s) => s.clone(),
            None if kind == FileKind::PackageJson => "{\n}\n".to_string(),
            None => String::new(),
        };
        Ok(WorkingFile { path, kind, original, text })
    }
}

// ---------------------------------------------------------------- pin

pub(crate) fn run(specs: Vec<String>, to: Option<String>, yes: bool, dry_run: bool) -> Result<()> {
    if specs.is_empty() {
        return Err(Error::new(Code::InvalidSpec, t(Key::PinNeedsSpecs))
            .help(t(Key::PinNeedsSpecsHelp)));
    }
    let parsed = parse_specs(&specs)?;
    let pins = resolve_all(parsed, dry_run)?;
    let forced = match to {
        Some(s) => Some(parse_to(&s)?),
        None => None,
    };
    let cwd = current_dir()?;

    let mut files: BTreeMap<PathBuf, WorkingFile> = BTreeMap::new();
    let mut changes = Vec::new();
    for pin in &pins {
        let dest = destination_for(pin, forced.as_ref(), &cwd)?;
        if !files.contains_key(&dest.path) {
            let file = WorkingFile::load(dest.path.clone(), dest.kind)?;
            files.insert(dest.path.clone(), file);
        }
        let file = files.get_mut(&dest.path).expect("file was just inserted");
        if let Some(change) = apply_pin(file, pin)? {
            changes.push(change);
        }
    }
    changes.sort_by(|a, b| a.path.cmp(&b.path));
    let file_changes = collect_files(&files);

    if dry_run {
        plan::header();
        for pin in &pins {
            println!("{}", tf!(Key::PlanPin, target = pin.shown));
            println!("{}", tf!(Key::PlanVersion, version = pin.version));
        }
        print_diff(&changes);
        for file in &file_changes {
            println!("{}", tf!(Key::PlanWrite, path = display_path(&file.path)));
        }
        return Ok(());
    }

    if changes.is_empty() {
        println!("{}", t(Key::PinNothing));
        return Ok(());
    }
    print_diff(&changes);
    if !confirm(yes)? {
        println!("{}", t(Key::PinNothing));
        return Ok(());
    }
    write_files(&file_changes)?;
    for change in &changes {
        println!(
            "{}",
            tf!(
                Key::PinWrote,
                name = change.name,
                version = change.version,
                path = display_path(&change.path)
            )
        );
    }
    Ok(())
}

fn parse_specs(specs: &[String]) -> Result<Vec<PinSpec>> {
    let mut out = Vec::new();
    let mut seen = BTreeSet::new();
    let mut pm_seen = false;
    for raw in specs {
        let spec = parse_one(raw)?;
        if let PinSpec::Pm { .. } = &spec {
            if pm_seen {
                return Err(Error::new(Code::InvalidSpec, t(Key::PinOnePackageManager))
                    .help(t(Key::PinOnePackageManagerHelp)));
            }
            pm_seen = true;
        }
        if !seen.insert(spec.name().to_string()) {
            return Err(Error::new(
                Code::InvalidSpec,
                tf!(Key::PinDuplicate, name = spec.name()),
            )
            .help(t(Key::PinDuplicateHelp)));
        }
        out.push(spec);
    }
    Ok(out)
}

fn parse_one(raw: &str) -> Result<PinSpec> {
    let input = raw.trim();
    if input.is_empty() {
        return Err(bad_target(raw));
    }
    let (name, version) = match input.split_once('@') {
        Some((name, version)) => (name.trim().to_ascii_lowercase(), Some(version.trim())),
        None => (input.to_ascii_lowercase(), None),
    };

    match name.as_str() {
        "node" | "bun" | "deno" => {
            let runtime = Runtime::parse(&name).expect("known runtime");
            let spec = match version {
                Some(v) if !v.is_empty() => spec::parse(v)?,
                Some(_) => return Err(bad_target(raw)),
                None => Spec::Latest,
            };
            Ok(PinSpec::Runtime {
                target: TargetSpec { runtime, spec, bare_runtime: false },
                shown: input.to_string(),
            })
        }
        "pnpm" | "yarn" | "npm" => {
            let version = version
                .filter(|v| !v.is_empty())
                .ok_or_else(|| {
                    Error::new(
                        Code::InvalidSpec,
                        tf!(Key::PinPmNeedsVersion, name = name),
                    )
                    .help(tf!(Key::PinPmNeedsVersionHelp, name = name))
                })?;
            let version = version.trim_start_matches('v');
            if version.is_empty()
                || version.chars().any(|c| c.is_whitespace() || c == '@')
            {
                return Err(bad_target(raw));
            }
            let shown = format!("{name}@{version}");
            Ok(PinSpec::Pm {
                name,
                version: version.to_string(),
                shown,
            })
        }
        _ => {
            // A bare version spec means node, exactly like install/use.
            if version.is_none() {
                if let Ok(spec) = spec::parse(input) {
                    return Ok(PinSpec::Runtime {
                        target: TargetSpec {
                            runtime: Runtime::Node,
                            spec,
                            bare_runtime: false,
                        },
                        shown: input.to_string(),
                    });
                }
            }
            Err(bad_target(raw))
        }
    }
}

fn bad_target(raw: &str) -> Error {
    Error::new(Code::InvalidSpec, tf!(Key::PinBadTarget, name = raw))
        .detail(t(Key::PinBadTargetDetail))
        .help(t(Key::PinBadTargetHelp))
}

fn resolve_all(specs: Vec<PinSpec>, dry_run: bool) -> Result<Vec<ResolvedPin>> {
    let mut out = Vec::new();
    for spec in specs {
        match spec {
            PinSpec::Pm { name, version, shown } => out.push(ResolvedPin {
                name,
                version,
                shown,
                kind: PinKind::PackageManager,
            }),
            PinSpec::Runtime { target, shown } => {
                let version = if dry_run {
                    resolve_prefer_installed_read_only(&target)?
                } else {
                    resolve_prefer_installed(&target)?
                };
                out.push(ResolvedPin {
                    name: target.runtime.as_str().to_string(),
                    version,
                    shown,
                    kind: PinKind::Runtime(target.runtime),
                });
            }
        }
    }
    Ok(out)
}

fn current_dir() -> Result<PathBuf> {
    std::env::current_dir()
        .map_err(|e| Error::new(Code::Store, t(Key::PinCwd)).detail(e.to_string()))
}

fn parse_to(raw: &str) -> Result<(PathBuf, FileKind)> {
    let path = PathBuf::from(raw);
    let name = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("");
    let kind = FileKind::from_name(name).ok_or_else(|| {
        Error::new(Code::InvalidSpec, tf!(Key::PinUnknownFile, file = raw))
            .help(t(Key::PinUnknownFileHelp))
    })?;
    Ok((path, kind))
}

fn destination_for(
    pin: &ResolvedPin,
    forced: Option<&(PathBuf, FileKind)>,
    cwd: &Path,
) -> Result<Destination> {
    if let Some((path, kind)) = forced {
        if !compatible(pin.kind, *kind) {
            return Err(incompatible(&pin.name, *kind));
        }
        return Ok(Destination { path: cwd.join(path), kind: *kind });
    }
    let kind = detect(pin, cwd)?;
    Ok(Destination { path: cwd.join(kind.file_name()), kind })
}

fn compatible(kind: PinKind, file: FileKind) -> bool {
    match kind {
        PinKind::Runtime(Runtime::Node) => matches!(
            file,
            FileKind::Nvmrc
                | FileKind::NodeVersion
                | FileKind::ToolVersions
                | FileKind::PackageJson
        ),
        PinKind::Runtime(Runtime::Bun) => {
            matches!(file, FileKind::BunVersion | FileKind::ToolVersions)
        }
        PinKind::Runtime(Runtime::Deno) => {
            matches!(file, FileKind::DenoVersion | FileKind::ToolVersions)
        }
        PinKind::PackageManager => file == FileKind::PackageJson,
    }
}

fn incompatible(name: &str, file: FileKind) -> Error {
    Error::new(
        Code::InvalidSpec,
        tf!(Key::PinToIncompatible, file = file.file_name(), name = name),
    )
    .help(t(Key::PinToIncompatibleHelp))
}

fn detect(pin: &ResolvedPin, cwd: &Path) -> Result<FileKind> {
    match pin.kind {
        PinKind::Runtime(Runtime::Node) => {
            if cwd.join(".nvmrc").is_file() {
                Ok(FileKind::Nvmrc)
            } else if cwd.join(".node-version").is_file() {
                Ok(FileKind::NodeVersion)
            } else if cwd.join(".tool-versions").is_file() {
                Ok(FileKind::ToolVersions)
            } else if cwd.join("package.json").is_file() {
                Ok(FileKind::PackageJson)
            } else {
                // Avoid creating a package.json just to hold a node pin.
                Ok(FileKind::Nvmrc)
            }
        }
        PinKind::Runtime(Runtime::Bun) => {
            if cwd.join(".bun-version").is_file() {
                Ok(FileKind::BunVersion)
            } else if tool_versions_has(cwd, "bun") {
                Ok(FileKind::ToolVersions)
            } else {
                Ok(FileKind::BunVersion)
            }
        }
        PinKind::Runtime(Runtime::Deno) => {
            if cwd.join(".deno-version").is_file() {
                Ok(FileKind::DenoVersion)
            } else if tool_versions_has(cwd, "deno") {
                Ok(FileKind::ToolVersions)
            } else {
                Ok(FileKind::DenoVersion)
            }
        }
        PinKind::PackageManager => {
            if cwd.join("package.json").is_file() {
                Ok(FileKind::PackageJson)
            } else {
                Err(Error::new(
                    Code::InvalidSpec,
                    tf!(Key::PinNoPackageJson, dir = cwd.display()),
                )
                .help(t(Key::PinNoPackageJsonHelp)))
            }
        }
    }
}

fn tool_versions_has(cwd: &Path, key: &str) -> bool {
    std::fs::read_to_string(cwd.join(".tool-versions"))
        .map(|text| tool_versions_value(&text, key).is_some())
        .unwrap_or(false)
}

fn apply_pin(file: &mut WorkingFile, pin: &ResolvedPin) -> Result<Option<Change>> {
    if file.kind.is_rc() {
        let old = first_value_line(&file.text);
        if old.as_deref() == Some(pin.version.as_str()) {
            return Ok(None);
        }
        file.text = set_rc_line(&file.text, &pin.version);
        return Ok(Some(Change {
            name: pin.name.clone(),
            version: pin.version.clone(),
            path: file.path.clone(),
            field: file.kind.file_name().to_string(),
            old,
            new: Some(pin.version.clone()),
        }));
    }

    if file.kind == FileKind::ToolVersions {
        let key = tool_key(pin.kind).expect("runtime pin in .tool-versions");
        let old = tool_versions_value(&file.text, key);
        if old.as_deref() == Some(pin.version.as_str()) {
            return Ok(None);
        }
        file.text = set_tool_versions(&file.text, key, &pin.version);
        return Ok(Some(Change {
            name: pin.name.clone(),
            version: pin.version.clone(),
            path: file.path.clone(),
            field: key.to_string(),
            old,
            new: Some(pin.version.clone()),
        }));
    }

    let mut doc = JsonDoc::parse(&file.text).map_err(|e| json_error(&file.path, e))?;
    let (path, field, value) = match pin.kind {
        PinKind::Runtime(Runtime::Node) => (
            vec!["engines", "node"],
            "engines.node".to_string(),
            pin.version.clone(),
        ),
        PinKind::PackageManager => (
            vec!["packageManager"],
            "packageManager".to_string(),
            format!("{}@{}", pin.name, pin.version),
        ),
        _ => return Err(incompatible(&pin.name, file.kind)),
    };
    let old = doc.string_value(&path);
    if old.as_deref() == Some(value.as_str()) {
        return Ok(None);
    }
    doc.set_string(&path, &value)
        .map_err(|e| json_error(&file.path, e))?;
    file.text = doc.text().to_string();
    Ok(Some(Change {
        name: pin.name.clone(),
        version: pin.version.clone(),
        path: file.path.clone(),
        field,
        old,
        new: Some(value),
    }))
}

// ---------------------------------------------------------------- unpin

pub(crate) fn run_unpin(
    targets: Vec<String>,
    to: Option<String>,
    yes: bool,
    dry_run: bool,
) -> Result<()> {
    if targets.is_empty() {
        return Err(Error::new(Code::InvalidSpec, t(Key::PinNeedsUnpinTarget))
            .help(t(Key::PinNeedsUnpinTargetHelp)));
    }
    let targets = parse_unpin_targets(&targets)?;
    let forced = match to {
        Some(s) => Some(parse_to(&s)?),
        None => None,
    };
    let cwd = current_dir()?;

    let mut files: BTreeMap<PathBuf, WorkingFile> = BTreeMap::new();
    let mut changes = Vec::new();
    for target in &targets {
        let dest = unpin_destination(target, forced.as_ref(), &cwd)?;
        if !files.contains_key(&dest.path) {
            let file = WorkingFile::load(dest.path.clone(), dest.kind)?;
            files.insert(dest.path.clone(), file);
        }
        let file = files.get_mut(&dest.path).expect("file was just inserted");
        match apply_unpin(file, target)? {
            Some(change) => changes.push(change),
            None => return Err(nothing_to_unpin(target)),
        }
    }
    changes.sort_by(|a, b| a.path.cmp(&b.path));
    let file_changes = collect_files(&files);

    if dry_run {
        plan::header();
        for target in &targets {
            println!("{}", tf!(Key::PlanUnpin, target = target.shown));
        }
        print_diff(&changes);
        for file in &file_changes {
            if is_delete(file) {
                println!("{}", tf!(Key::PlanDelete, path = display_path(&file.path)));
            } else {
                println!("{}", tf!(Key::PlanWrite, path = display_path(&file.path)));
            }
        }
        return Ok(());
    }

    if changes.is_empty() {
        println!("{}", t(Key::PinNothing));
        return Ok(());
    }
    print_diff(&changes);
    if !confirm(yes)? {
        println!("{}", t(Key::PinNothing));
        return Ok(());
    }
    write_files(&file_changes)?;
    for change in &changes {
        println!(
            "{}",
            tf!(
                Key::PinRemoved,
                name = change.name,
                path = display_path(&change.path)
            )
        );
    }
    for file in &file_changes {
        if is_delete(file) {
            println!("{}", tf!(Key::PinDeleted, path = display_path(&file.path)));
        }
    }
    Ok(())
}

fn parse_unpin_targets(raw: &[String]) -> Result<Vec<UnpinTarget>> {
    let mut out = Vec::new();
    let mut seen = BTreeSet::new();
    for value in raw {
        let target = parse_unpin_one(value)?;
        if !seen.insert(target.name.clone()) {
            return Err(Error::new(
                Code::InvalidSpec,
                tf!(Key::PinDuplicate, name = target.name),
            )
            .help(t(Key::PinDuplicateHelp)));
        }
        out.push(target);
    }
    Ok(out)
}

fn parse_unpin_one(raw: &str) -> Result<UnpinTarget> {
    let input = raw.trim();
    if input.is_empty() {
        return Err(bad_target(raw));
    }
    let (name, version) = match input.split_once('@') {
        Some((name, version)) => (name.trim().to_ascii_lowercase(), Some(version.trim())),
        None => (input.to_ascii_lowercase(), None),
    };
    if matches!(version, Some("")) {
        return Err(bad_target(raw));
    }
    let kind = match name.as_str() {
        "node" => PinKind::Runtime(Runtime::Node),
        "bun" => PinKind::Runtime(Runtime::Bun),
        "deno" => PinKind::Runtime(Runtime::Deno),
        "pnpm" | "yarn" | "npm" => PinKind::PackageManager,
        _ => return Err(bad_target(raw)),
    };
    Ok(UnpinTarget {
        name,
        kind,
        expected: version.map(|v| v.to_string()),
        shown: input.to_string(),
    })
}

fn unpin_destination(
    target: &UnpinTarget,
    forced: Option<&(PathBuf, FileKind)>,
    cwd: &Path,
) -> Result<Destination> {
    if let Some((path, kind)) = forced {
        if !compatible(target.kind, *kind) {
            return Err(incompatible(&target.name, *kind));
        }
        return Ok(Destination { path: cwd.join(path), kind: *kind });
    }
    let candidates = unpin_candidates(target, cwd)?;
    match candidates.len() {
        0 => Err(nothing_to_unpin(target)),
        1 => Ok(candidates.into_iter().next().expect("one candidate")),
        _ => {
            let files = candidates
                .iter()
                .map(|d| display_path(&d.path))
                .collect::<Vec<_>>()
                .join(", ");
            Err(Error::new(
                Code::InvalidSpec,
                tf!(Key::PinUnpinAmbiguous, name = target.name, files = files),
            )
            .help(tf!(Key::PinUnpinAmbiguousHelp, name = target.name)))
        }
    }
}

fn unpin_candidates(target: &UnpinTarget, cwd: &Path) -> Result<Vec<Destination>> {
    let mut out = Vec::new();
    match target.kind {
        PinKind::Runtime(Runtime::Node) => {
            add_rc(&mut out, cwd, ".nvmrc", FileKind::Nvmrc);
            add_rc(&mut out, cwd, ".node-version", FileKind::NodeVersion);
            add_tool(&mut out, cwd, "nodejs");
            add_package_json_node(&mut out, cwd)?;
        }
        PinKind::Runtime(Runtime::Bun) => {
            add_rc(&mut out, cwd, ".bun-version", FileKind::BunVersion);
            add_tool(&mut out, cwd, "bun");
        }
        PinKind::Runtime(Runtime::Deno) => {
            add_rc(&mut out, cwd, ".deno-version", FileKind::DenoVersion);
            add_tool(&mut out, cwd, "deno");
        }
        PinKind::PackageManager => add_package_json_pm(&mut out, cwd, &target.name)?,
    }
    Ok(out)
}

fn add_rc(out: &mut Vec<Destination>, cwd: &Path, name: &str, kind: FileKind) {
    let path = cwd.join(name);
    if let Ok(text) = std::fs::read_to_string(&path) {
        if first_value_line(&text).is_some() {
            out.push(Destination { path, kind });
        }
    }
}

fn add_tool(out: &mut Vec<Destination>, cwd: &Path, key: &str) {
    let path = cwd.join(".tool-versions");
    if let Ok(text) = std::fs::read_to_string(&path) {
        if tool_versions_value(&text, key).is_some() {
            out.push(Destination { path, kind: FileKind::ToolVersions });
        }
    }
}

fn add_package_json_node(out: &mut Vec<Destination>, cwd: &Path) -> Result<()> {
    let path = cwd.join("package.json");
    if !path.is_file() {
        return Ok(());
    }
    let text = std::fs::read_to_string(&path)
        .map_err(|e| Error::new(Code::Store, tf!(Key::PinRead, path = path.display())).detail(e.to_string()))?;
    let doc = JsonDoc::parse(&text).map_err(|e| json_error(&path, e))?;
    if doc.has(&["engines", "node"]) {
        out.push(Destination { path, kind: FileKind::PackageJson });
    }
    Ok(())
}

fn add_package_json_pm(out: &mut Vec<Destination>, cwd: &Path, name: &str) -> Result<()> {
    let path = cwd.join("package.json");
    if !path.is_file() {
        return Ok(());
    }
    let text = std::fs::read_to_string(&path)
        .map_err(|e| Error::new(Code::Store, tf!(Key::PinRead, path = path.display())).detail(e.to_string()))?;
    let doc = JsonDoc::parse(&text).map_err(|e| json_error(&path, e))?;
    if let Some(value) = doc.string_value(&["packageManager"]) {
        let prefix = format!("{}@", name.to_ascii_lowercase());
        if value.to_ascii_lowercase().starts_with(&prefix) {
            out.push(Destination { path, kind: FileKind::PackageJson });
        }
    }
    Ok(())
}

fn apply_unpin(file: &mut WorkingFile, target: &UnpinTarget) -> Result<Option<Change>> {
    if file.kind.is_rc() {
        let Some((text, old)) =
            remove_rc_line(&file.path, &file.text, target.expected.as_deref(), &target.name)?
        else {
            return Ok(None);
        };
        file.text = text;
        return Ok(Some(Change {
            name: target.name.clone(),
            version: old.clone(),
            path: file.path.clone(),
            field: file.kind.file_name().to_string(),
            old: Some(old),
            new: None,
        }));
    }

    if file.kind == FileKind::ToolVersions {
        let key = tool_key(target.kind).expect("runtime unpin in .tool-versions");
        let Some((text, old)) = remove_tool_versions(
            &file.path,
            &file.text,
            key,
            target.expected.as_deref(),
            &target.name,
        )?
        else {
            return Ok(None);
        };
        file.text = text;
        return Ok(Some(Change {
            name: target.name.clone(),
            version: old.clone(),
            path: file.path.clone(),
            field: key.to_string(),
            old: Some(old),
            new: None,
        }));
    }

    let mut doc = JsonDoc::parse(&file.text).map_err(|e| json_error(&file.path, e))?;
    match target.kind {
        PinKind::Runtime(Runtime::Node) => {
            let Some(old) = doc.string_value(&["engines", "node"]) else {
                return Ok(None);
            };
            check_removable(
                &file.path,
                "engines.node",
                &old,
                target.expected.as_deref(),
                &target.name,
            )?;
            doc.remove(&["engines", "node"])
                .map_err(|e| json_error(&file.path, e))?;
            if doc.is_empty_object(&["engines"]) {
                doc.remove(&["engines"])
                    .map_err(|e| json_error(&file.path, e))?;
            }
            file.text = doc.text().to_string();
            Ok(Some(Change {
                name: target.name.clone(),
                version: old.clone(),
                path: file.path.clone(),
                field: "engines.node".to_string(),
                old: Some(old),
                new: None,
            }))
        }
        PinKind::PackageManager => {
            let Some(old) = doc.string_value(&["packageManager"]) else {
                return Ok(None);
            };
            let prefix = format!("{}@", target.name);
            if !old
                .to_ascii_lowercase()
                .starts_with(&prefix.to_ascii_lowercase())
            {
                return Err(mismatch(
                    &file.path,
                    "packageManager",
                    &old,
                    &prefix,
                    &target.name,
                ));
            }
            let current = &old[prefix.len()..];
            if let Some(expected) = target.expected.as_deref() {
                if !same_version(current, expected) {
                    return Err(mismatch(
                        &file.path,
                        "packageManager",
                        &old,
                        &format!("{prefix}{expected}"),
                        &target.name,
                    ));
                }
            } else if current.trim().is_empty() {
                return Err(ambiguous(&file.path));
            }
            doc.remove(&["packageManager"])
                .map_err(|e| json_error(&file.path, e))?;
            file.text = doc.text().to_string();
            Ok(Some(Change {
                name: target.name.clone(),
                version: old.clone(),
                path: file.path.clone(),
                field: "packageManager".to_string(),
                old: Some(old),
                new: None,
            }))
        }
        _ => Err(incompatible(&target.name, file.kind)),
    }
}

// ---------------------------------------------------------------- diff / consent / writes

fn print_diff(changes: &[Change]) {
    if changes.is_empty() {
        return;
    }
    println!("{}", t(Key::PinWillModify));
    let mut last: Option<&Path> = None;
    for change in changes {
        if last != Some(change.path.as_path()) {
            println!("  {}", display_path(&change.path));
            last = Some(change.path.as_path());
        }
        match (&change.old, &change.new) {
            (Some(old), Some(new)) => println!(
                "{}",
                tf!(Key::PinFieldChange, field = change.field, old = old, new = new)
            ),
            (None, Some(new)) => println!(
                "{}",
                tf!(Key::PinFieldNew, field = change.field, new = new)
            ),
            (Some(old), None) => println!(
                "{}",
                tf!(Key::PinFieldRemove, field = change.field, old = old)
            ),
            (None, None) => {}
        }
    }
}

fn confirm(yes: bool) -> Result<bool> {
    if yes {
        return Ok(true);
    }
    if !std::io::stdin().is_terminal() {
        return Err(Error::new(Code::Unsupported, t(Key::PinNeedsYes))
            .help(t(Key::PinNeedsYesHelp)));
    }
    print!("{}", t(Key::PinConfirm));
    std::io::stdout().flush().ok();
    let mut line = String::new();
    std::io::stdin().read_line(&mut line).map_err(|e| {
        Error::new(Code::Store, t(Key::PickStdin)).detail(e.to_string())
    })?;
    let answer = line.trim();
    Ok(answer.eq_ignore_ascii_case("y") || answer.eq_ignore_ascii_case("yes"))
}

fn collect_files(files: &BTreeMap<PathBuf, WorkingFile>) -> Vec<FileChange> {
    files
        .values()
        .filter_map(|file| {
            let old = file.original.clone().unwrap_or_default();
            if file.text == old {
                None
            } else {
                Some(FileChange {
                    path: file.path.clone(),
                    original: file.original.clone(),
                    text: file.text.clone(),
                })
            }
        })
        .collect()
}

fn is_delete(file: &FileChange) -> bool {
    file.text.trim().is_empty() && file.original.is_some()
}

fn write_files(files: &[FileChange]) -> Result<()> {
    let mut temps: Vec<(PathBuf, PathBuf)> = Vec::new();
    let mut deletes: Vec<&Path> = Vec::new();

    for file in files {
        if is_delete(file) {
            deletes.push(&file.path);
            continue;
        }
        let parent = file
            .path
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .unwrap_or_else(|| Path::new("."));
        paths::ensure_dir(parent)?;
        let name = file
            .path
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("file");
        let tmp = parent.join(format!(".{name}.rose-{}.tmp", std::process::id()));
        std::fs::write(&tmp, &file.text).map_err(|e| {
            Error::new(Code::Store, tf!(Key::PinWrite, path = tmp.display()))
                .detail(e.to_string())
        })?;
        temps.push((tmp, file.path.clone()));
    }

    for (tmp, target) in &temps {
        if let Err(e) = std::fs::rename(tmp, target) {
            for (tmp, _) in &temps {
                let _ = std::fs::remove_file(tmp);
            }
            return Err(Error::new(
                Code::Store,
                tf!(Key::PinWrite, path = target.display()),
            )
            .detail(e.to_string()));
        }
    }

    for path in deletes {
        std::fs::remove_file(path).map_err(|e| {
            Error::new(Code::Store, tf!(Key::PinWrite, path = path.display()))
                .detail(e.to_string())
        })?;
    }
    Ok(())
}

fn display_path(path: &Path) -> String {
    if let Ok(cwd) = std::env::current_dir() {
        if let Ok(rel) = path.strip_prefix(&cwd) {
            return rel.display().to_string();
        }
    }
    path.display().to_string()
}

// ---------------------------------------------------------------- text helpers

/// Splits text into `(body, line ending)` pairs, preserving CRLF.
fn lines_with_endings(text: &str) -> Vec<(&str, &str)> {
    let mut out = Vec::new();
    let mut start = 0;
    let bytes = text.as_bytes();
    for (i, b) in bytes.iter().enumerate() {
        if *b == b'\n' {
            let end = if i > start && bytes[i - 1] == b'\r' { i - 1 } else { i };
            out.push((&text[start..end], &text[end..=i]));
            start = i + 1;
        }
    }
    if start < text.len() {
        out.push((&text[start..], ""));
    }
    out
}

fn is_value_line(body: &str) -> bool {
    let trimmed = body.trim();
    !trimmed.is_empty() && !trimmed.starts_with('#')
}

fn first_value_line(text: &str) -> Option<String> {
    lines_with_endings(text)
        .into_iter()
        .map(|(body, _)| body.trim())
        .find(|body| !body.is_empty() && !body.starts_with('#'))
        .map(|body| body.to_string())
}

fn set_rc_line(text: &str, version: &str) -> String {
    let eol = if text.contains("\r\n") { "\r\n" } else { "\n" };
    let mut out = String::new();
    let mut replaced = false;
    for (body, ending) in lines_with_endings(text) {
        if !replaced && is_value_line(body) {
            out.push_str(version);
            out.push_str(ending);
            replaced = true;
        } else {
            out.push_str(body);
            out.push_str(ending);
        }
    }
    if !replaced {
        if !out.is_empty() && !out.ends_with('\n') {
            out.push_str(eol);
        }
        out.push_str(version);
        out.push_str(eol);
    }
    out
}

fn remove_rc_line(
    path: &Path,
    text: &str,
    expected: Option<&str>,
    name: &str,
) -> Result<Option<(String, String)>> {
    let lines = lines_with_endings(text);
    let Some(index) = lines.iter().position(|(body, _)| is_value_line(body)) else {
        return Ok(None);
    };
    let old = lines[index].0.trim().to_string();
    check_removable(path, "version", &old, expected, name)?;
    let mut out = String::new();
    for (i, (body, ending)) in lines.iter().enumerate() {
        if i != index {
            out.push_str(body);
            out.push_str(ending);
        }
    }
    Ok(Some((out, old)))
}

fn tool_key(kind: PinKind) -> Option<&'static str> {
    match kind {
        PinKind::Runtime(Runtime::Node) => Some("nodejs"),
        PinKind::Runtime(Runtime::Bun) => Some("bun"),
        PinKind::Runtime(Runtime::Deno) => Some("deno"),
        PinKind::PackageManager => None,
    }
}

fn matches_tool(name: &str, key: &str) -> bool {
    name.eq_ignore_ascii_case(key)
        || (key.eq_ignore_ascii_case("nodejs") && name.eq_ignore_ascii_case("node"))
}

fn tool_line_matches(body: &str, key: &str) -> bool {
    let trimmed = body.trim();
    if trimmed.is_empty() || trimmed.starts_with('#') {
        return false;
    }
    trimmed
        .split_whitespace()
        .next()
        .map(|name| matches_tool(name, key))
        .unwrap_or(false)
}

fn tool_line_value(body: &str) -> Option<String> {
    body.trim()
        .split_whitespace()
        .nth(1)
        .map(|version| version.to_string())
}

fn tool_versions_value(text: &str, key: &str) -> Option<String> {
    lines_with_endings(text)
        .into_iter()
        .find_map(|(body, _)| {
            if tool_line_matches(body, key) {
                tool_line_value(body)
            } else {
                None
            }
        })
}

fn set_tool_versions(text: &str, key: &str, version: &str) -> String {
    let eol = if text.contains("\r\n") { "\r\n" } else { "\n" };
    let mut out = String::new();
    let mut replaced = false;
    for (body, ending) in lines_with_endings(text) {
        if !replaced && tool_line_matches(body, key) {
            let indent: String = body
                .chars()
                .take_while(|c| *c == ' ' || *c == '\t')
                .collect();
            out.push_str(&format!("{indent}{key} {version}"));
            out.push_str(ending);
            replaced = true;
        } else {
            out.push_str(body);
            out.push_str(ending);
        }
    }
    if !replaced {
        if !out.is_empty() && !out.ends_with('\n') {
            out.push_str(eol);
        }
        out.push_str(&format!("{key} {version}{eol}"));
    }
    out
}

fn remove_tool_versions(
    path: &Path,
    text: &str,
    key: &str,
    expected: Option<&str>,
    name: &str,
) -> Result<Option<(String, String)>> {
    let lines = lines_with_endings(text);
    let Some(index) = lines.iter().position(|(body, _)| tool_line_matches(body, key)) else {
        return Ok(None);
    };
    let old = tool_line_value(lines[index].0).unwrap_or_default();
    check_removable(path, key, &old, expected, name)?;
    let mut out = String::new();
    for (i, (body, ending)) in lines.iter().enumerate() {
        if i != index {
            out.push_str(body);
            out.push_str(ending);
        }
    }
    Ok(Some((out, old)))
}

fn check_removable(
    path: &Path,
    field: &str,
    current: &str,
    expected: Option<&str>,
    name: &str,
) -> Result<()> {
    if let Some(expected) = expected {
        if !same_version(current, expected) {
            return Err(mismatch(path, field, current, expected, name));
        }
    } else if spec::parse_version(current).is_none() {
        return Err(ambiguous(path));
    }
    Ok(())
}

fn same_version(a: &str, b: &str) -> bool {
    a.trim().trim_start_matches('v') == b.trim().trim_start_matches('v')
}

fn mismatch(path: &Path, field: &str, current: &str, expected: &str, name: &str) -> Error {
    Error::new(
        Code::InvalidSpec,
        tf!(
            Key::PinUnpinMismatch,
            field = field,
            path = display_path(path),
            current = current,
            expected = expected
        ),
    )
    .help(tf!(Key::PinUnpinMismatchHelp, name = name))
}

fn ambiguous(path: &Path) -> Error {
    Error::new(
        Code::InvalidSpec,
        tf!(Key::PinRcAmbiguous, path = display_path(path)),
    )
    .help(t(Key::PinRcAmbiguousHelp))
}

fn nothing_to_unpin(target: &UnpinTarget) -> Error {
    Error::new(
        Code::InvalidSpec,
        tf!(Key::PinNothingToUnpin, name = target.name),
    )
    .help(t(Key::PinNothingToUnpinHelp))
}

fn json_error(path: &Path, detail: String) -> Error {
    Error::new(
        Code::Store,
        tf!(Key::PinJson, path = display_path(path), detail = detail),
    )
    .help(t(Key::PinJsonHelp))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pin(raw: &str) -> ResolvedPin {
        ResolvedPin {
            name: "node".to_string(),
            version: "20.11.1".to_string(),
            shown: raw.to_string(),
            kind: PinKind::Runtime(Runtime::Node),
        }
    }

    #[test]
    fn parses_pin_specs() {
        let specs = parse_specs(&[
            "node@20".to_string(),
            "bun@1.2".to_string(),
            "deno@2".to_string(),
            "pnpm@9.15.4".to_string(),
        ])
        .unwrap();
        assert_eq!(specs.len(), 4);
        assert_eq!(specs[0].name(), "node");
        assert_eq!(specs[3].name(), "pnpm");

        for pm in ["pnpm@9.15.4", "yarn@4", "npm@10"] {
            let specs = parse_specs(&[pm.to_string()]).unwrap();
            assert_eq!(specs.len(), 1);
            assert_eq!(specs[0].name(), pm.split('@').next().unwrap());
        }

        // bare version specs imply node, like install/use
        let specs = parse_specs(&["20".to_string()]).unwrap();
        assert_eq!(specs[0].name(), "node");
    }

    #[test]
    fn rejects_unknown_duplicate_and_versionless_package_managers() {
        assert!(parse_specs(&["python@3".to_string()]).is_err());
        assert!(parse_specs(&["pnpm".to_string()]).is_err());
        assert!(parse_specs(&["node@20".to_string(), "node@22".to_string()]).is_err());
        assert!(parse_specs(&["pnpm@9".to_string(), "yarn@4".to_string()]).is_err());
    }

    #[test]
    fn detects_destinations_by_existing_files() {
        let dir = std::env::temp_dir().join(format!("rose-pin-detect-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();

        let node = pin("node@20");
        assert_eq!(detect(&node, &dir).unwrap(), FileKind::Nvmrc);

        std::fs::write(dir.join("package.json"), "{}\n").unwrap();
        assert_eq!(detect(&node, &dir).unwrap(), FileKind::PackageJson);

        std::fs::write(dir.join(".node-version"), "20\n").unwrap();
        assert_eq!(detect(&node, &dir).unwrap(), FileKind::NodeVersion);

        std::fs::write(dir.join(".nvmrc"), "20\n").unwrap();
        assert_eq!(detect(&node, &dir).unwrap(), FileKind::Nvmrc);

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn updates_and_removes_rc_lines() {
        assert_eq!(set_rc_line("", "20.11.1"), "20.11.1\n");
        assert_eq!(set_rc_line("18\n", "20.11.1"), "20.11.1\n");
        assert_eq!(
            set_rc_line("# pinned\n18\n", "20.11.1"),
            "# pinned\n20.11.1\n"
        );
        assert_eq!(
            set_rc_line("18\r\n", "20.11.1"),
            "20.11.1\r\n"
        );

        let (text, old) = remove_rc_line(Path::new(".nvmrc"), "18.20.4\n20.11.1\n", None, "node")
            .unwrap()
            .unwrap();
        assert_eq!(old, "18.20.4");
        assert_eq!(text, "20.11.1\n");
        assert!(remove_rc_line(Path::new(".nvmrc"), "", None, "node")
            .unwrap()
            .is_none());
    }

    #[test]
    fn updates_and_removes_tool_versions() {
        let text = "nodejs 18.20.4\nbun 1.2.10\n";
        assert_eq!(
            set_tool_versions(text, "nodejs", "20.11.1"),
            "nodejs 20.11.1\nbun 1.2.10\n"
        );
        assert_eq!(
            set_tool_versions(text, "deno", "2.1.4"),
            "nodejs 18.20.4\nbun 1.2.10\ndeno 2.1.4\n"
        );
        assert_eq!(tool_versions_value(text, "nodejs").as_deref(), Some("18.20.4"));
        assert_eq!(tool_versions_value(text, "node").as_deref(), Some("18.20.4"));

        let (new_text, old) = remove_tool_versions(
            Path::new(".tool-versions"),
            text,
            "bun",
            None,
            "bun",
        )
        .unwrap()
        .unwrap();
        assert_eq!(old, "1.2.10");
        assert_eq!(new_text, "nodejs 18.20.4\n");
    }

    #[test]
    fn package_manager_unpin_requires_exact_prefix() {
        let original = "{\n  \"packageManager\": \"pnpm@9.15.4\"\n}\n";
        let mut file = WorkingFile {
            path: PathBuf::from("package.json"),
            kind: FileKind::PackageJson,
            original: Some(original.to_string()),
            text: original.to_string(),
        };
        let target = UnpinTarget {
            name: "pnpm".to_string(),
            kind: PinKind::PackageManager,
            expected: None,
            shown: "pnpm".to_string(),
        };
        let change = apply_unpin(&mut file, &target).unwrap().unwrap();
        assert_eq!(change.old.as_deref(), Some("pnpm@9.15.4"));
        assert_eq!(file.text, "{}\n");

        let mut file = WorkingFile {
            path: PathBuf::from("package.json"),
            kind: FileKind::PackageJson,
            original: Some(original.to_string()),
            text: original.to_string(),
        };
        let target = UnpinTarget {
            name: "yarn".to_string(),
            kind: PinKind::PackageManager,
            expected: None,
            shown: "yarn".to_string(),
        };
        assert!(apply_unpin(&mut file, &target).is_err());
    }

    #[test]
    fn refuses_to_remove_a_range() {
        let path = Path::new("package.json");
        assert!(check_removable(path, "engines.node", ">=18", None, "node").is_err());
        assert!(check_removable(path, "engines.node", "20.11.1", None, "node").is_ok());
        assert!(check_removable(path, "engines.node", "20.11.1", Some("22"), "node").is_err());
    }
}
