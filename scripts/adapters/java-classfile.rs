//! Offline HttpRootAotCli lowering and direct execution of the emitted Java
//! class. The CI caller supplies a clean, pinned checkout and a fresh output
//! directory. No Native Image binary or Truffle launcher is used here.
use std::{
    env, fs, io,
    os::unix::process::CommandExt,
    path::{Path, PathBuf},
    process::Command,
};

fn entry_name(entry: &str) -> io::Result<&str> {
    if entry
        .strip_prefix("dev.oreslang.generated.HttpRoot_")
        .is_some_and(|hash| {
            hash.len() == 64
                && hash
                    .bytes()
                    .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase())
        })
    {
        Ok(entry)
    } else {
        Err(io::Error::other("unexpected direct Java entry point"))
    }
}

fn source_key(root: &Path, source: &Path) -> io::Result<PathBuf> {
    let relative = source
        .strip_prefix(root)
        .map_err(|_| io::Error::other("source outside Spin"))?;
    if relative.extension().is_none_or(|ext| ext != "atto")
        || !relative
            .components()
            .all(|p| matches!(p, std::path::Component::Normal(_)))
    {
        return Err(io::Error::other("expected a Spin .atto source"));
    }
    Ok(relative.to_owned())
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args = env::args_os().skip(1).collect::<Vec<_>>();
    let (build, source) = match args.as_slice() {
        [flag, source] if flag == "--prepare" => (true, source),
        [platform, grant, source]
            if platform == "--platform=server" && grant == "--allow-net=127.0.0.1:0" =>
        {
            (false, source)
        }
        _ => {
            return Err(
                "expected --prepare FILE or --platform=server --allow-net=127.0.0.1:0 FILE".into(),
            )
        }
    };
    let path = |key| {
        env::var_os(key)
            .map(PathBuf::from)
            .ok_or_else(|| io::Error::other(format!("missing {key}")))
    };
    let compiler = path("SPIN_JAVA_CHECKOUT")?;
    let source = Path::new(source).canonicalize()?;
    let key = source_key(&env::current_dir()?, &source)?;
    let output = path("SPIN_JAVA_CLASSES")?.join(key);
    let classes = output.join("classes");
    let entry_file = output.join("entry");
    let target = compiler.join("target");
    let jars = fs::read_to_string(target.join("classpath.txt"))?;
    let mut cp = vec![target.join("classes")];
    cp.extend(env::split_paths(jars.trim()));
    let mut java = Command::new(path("JAVA_HOME")?.join("bin/java"));
    java.arg("--enable-native-access=ALL-UNNAMED");
    if build {
        fs::create_dir_all(output.parent().unwrap())?;
        fs::create_dir(&output)?;
        let result = java
            .arg("-cp")
            .arg(env::join_paths(cp)?)
            .arg("dev.oreslang.compiler.HttpRootAotCli")
            .arg(&source)
            .arg(&classes)
            .output()?;
        if !result.status.success() {
            eprintln!("{}", String::from_utf8_lossy(&result.stderr));
            return Err(format!(
                "direct lowering failed for {} ({})",
                source.display(),
                result.status
            )
            .into());
        }
        let name = std::str::from_utf8(&result.stdout)?.trim();
        let entry = entry_name(name)?;
        if !classes.join(entry.replace('.', "/") + ".class").is_file() {
            return Err("missing compiled Java class".into());
        }
        fs::write(entry_file, entry)?;
        println!("classfile source={} entry={entry}", source.display());
        return Ok(());
    }
    let workers = env::var("ATTO_ROOT_CARRIERS")?.parse::<u32>()?;
    if !(1..=64).contains(&workers) {
        return Err("invalid control worker count".into());
    }
    let library = target
        .join("native")
        .join(format!("liboresthread.{}", env::consts::DLL_EXTENSION));
    let name = fs::read_to_string(entry_file)?;
    let entry = entry_name(&name)?;
    cp.insert(0, classes);
    Err(java
        .arg(format!(
            "-Dores.thread.native.path={}",
            library.canonicalize()?.display()
        ))
        .arg(format!("-Dores.runtime.control.parallelism={workers}"))
        .arg("-cp")
        .arg(env::join_paths(cp)?)
        .arg(entry)
        .arg(&args[1])
        .exec()
        .into())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rejects_crossed_launchers_and_malformed_entry_names() {
        let name = format!("dev.oreslang.generated.HttpRoot_{}", "a0".repeat(32));
        assert_eq!(entry_name(&name).unwrap(), name);
        for wrong in [
            "dev.oreslang.launcher.OresMain",
            "-jar",
            &name[1..],
            &format!("{name}\nother"),
        ] {
            assert!(entry_name(wrong).is_err());
        }
    }
    #[test]
    fn different_sources_cannot_alias_by_basename() {
        let root = Path::new("/spin");
        let key = |source: &str| source_key(root, Path::new(source));
        assert_ne!(
            key("/spin/tests/server.atto").unwrap(),
            key("/spin/examples/server.atto").unwrap()
        );
        for wrong in [
            "/other/server.atto",
            "/spin/../server.atto",
            "/spin/server.java",
        ] {
            assert!(key(wrong).is_err());
        }
    }
}
