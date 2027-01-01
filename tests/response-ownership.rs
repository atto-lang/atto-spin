//! Check an actual Spin response and three independent ownership violations.
//! Invoke with SPIN_ROOT, absolute compiler adapter and a fresh scratch directory.
use std::{env, fs, io, path::Path, process::Command};

const CALL: &str = "spin.text(take! request, 200, body);";

fn diagnostic(case: &str, line: &str) -> bool {
    let word = |s: &str| {
        line.split(|c: char| !c.is_alphanumeric() && c != '_')
            .any(|w| w == s)
    };
    match case {
        "callsite_mut" => word("E_CALLSITE_MUT_REQUIRES_BORROW"),
        "borrow" => line.split_once("OWNERSHIP").is_some_and(|(_, tail)| {
            !tail.starts_with(|c: char| c.is_alphanumeric() || c == '_')
                && tail.split_once("take!").is_some_and(|(reason, _)| {
                    reason
                        .split(|c: char| !c.is_alphanumeric() && c != '_')
                        .any(|s| matches!(s, "keeps" | "kept"))
                })
        }),
        "reuse" => {
            line.contains("E_MOVED: use of moved value 'request'")
                || line
                    .split_once("use after move: request")
                    .is_some_and(|(_, tail)| {
                        !tail.starts_with(|c: char| c.is_alphanumeric() || c == '_')
                    })
                || line
                    .split_once("NET_NOMINAL_MOVED: ")
                    .is_some_and(|(_, tail)| tail.contains("owner request has already moved"))
        }
        _ => false,
    }
}

fn copy_package(source: &Path, dest: &Path) -> io::Result<()> {
    fs::create_dir_all(dest)?;
    for entry in fs::read_dir(source)? {
        let entry = entry?;
        let kind = entry.file_type()?;
        let target = dest.join(entry.file_name());
        if kind.is_file() {
            fs::copy(entry.path(), target)?;
        } else if kind.is_dir() {
            copy_package(&entry.path(), &target)?;
        } else {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "unexpected package link",
            ));
        }
    }
    Ok(())
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = env::args_os().skip(1).collect();
    let [root, adapter, scratch] = &args[..] else {
        return Err("usage: response-ownership SPIN_ROOT ADAPTER FRESH_DIRECTORY".into());
    };
    let root = Path::new(root).canonicalize()?;
    let adapter = Path::new(adapter);
    if !adapter.is_absolute() || !adapter.is_file() {
        return Err("expected an absolute adapter path".into());
    }
    let timeout = env::var_os("SPIN_TIMEOUT").unwrap_or_else(|| "timeout".into());
    let scratch = Path::new(scratch);
    fs::create_dir(scratch)?;
    let scratch = scratch.canonicalize()?;
    for package in [".", "dependencies/http-routing", "dependencies/otel"] {
        let from = root.join(package);
        let to = scratch.join(package);
        copy_package(&from.join("src"), &to.join("src"))?;
        fs::copy(from.join(".atto.pkg.toml"), to.join(".atto.pkg.toml"))?;
    }
    let file = scratch.join("examples/mixed.atto");
    fs::create_dir(scratch.join("examples"))?;
    let original = fs::read_to_string(root.join("examples/mixed.atto"))?;
    if original.matches(CALL).count() != 1 {
        return Err("expected one echo response transfer".into());
    }
    for (case, call) in [
        ("transfer", CALL.to_owned()),
        ("callsite_mut", CALL.replace("take!", "mut")),
        ("borrow", CALL.replace("take!", "borrow!")),
        (
            "reuse",
            format!("{CALL}\n    request.set_header(\"X-Late\", \"invalid\");"),
        ),
    ] {
        fs::write(&file, original.replace(CALL, &call))?;
        let out = Command::new(&timeout)
            .args(["--kill-after=10s", "90s"])
            .arg(adapter)
            .args(["--check", "--platform=server"])
            .arg(&file)
            .output()?;
        let stderr = String::from_utf8_lossy(&out.stderr);
        let accepted = if case == "transfer" {
            out.status.success()
        } else {
            out.status.code() == Some(1) && stderr.lines().any(|line| diagnostic(case, line))
        };
        if !accepted {
            return Err(format!(
                "response ownership {case}: unexpected {}\n{stderr}",
                out.status
            )
            .into());
        }
    }
    println!("SPIN_RESPONSE_OWNERSHIP_PASS transferred=1 borrowed_rejected=1 reuse_rejected=1 callsite_mut_rejected=1");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn recognizes_only_the_intended_rejection() {
        assert!(diagnostic(
            "callsite_mut",
            "E_CALLSITE_MUT_REQUIRES_BORROW: invalid"
        ));
        assert!(!diagnostic(
            "callsite_mut",
            "E_CALLSITE_MUT_REQUIRES_BORROW_OTHER"
        ));
        for s in [
            "E_OWNERSHIP: argument kept by callable needs take!",
            "NET_NOMINAL_OWNERSHIP: keeps request, expected take!",
        ] {
            assert!(diagnostic("borrow", s));
            assert!(!diagnostic("reuse", s));
        }
        for s in [
            "E_MOVED: use of moved value 'request'",
            "use after move: request",
            "NET_NOMINAL_MOVED: local owner request has already moved",
        ] {
            assert!(diagnostic("reuse", s));
        }
        assert!(!diagnostic("reuse", "use after move: request_id"));
        assert!(!diagnostic("borrow", "E_OWNERSHIP: expected take!"));
        assert!(!diagnostic("borrow", "OWNERSHIP_BAD kept take!"));
        assert!(!diagnostic("reuse", "unresolved package"));
    }
}
