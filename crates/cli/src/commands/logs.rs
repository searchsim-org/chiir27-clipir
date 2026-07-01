use anyhow::{bail, Result};
use std::process::Command;

fn logs_dir() -> std::path::PathBuf {
    let home = std::env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    if cfg!(target_os = "macos") {
        std::path::PathBuf::from(home).join("Library/Application Support/clipir/logs")
    } else {
        std::path::PathBuf::from(home).join(".local/share/clipir/logs")
    }
}

/// Resolve the active log file for a service.
///
/// The daemon logs via `tracing_appender` daily rotation, so its file is named
/// `daemon.log.YYYY-MM-DD` (a dated suffix) rather than a plain `daemon.log`.
/// The worker writes a single `worker.log`. This resolves either shape by
/// returning the most recently written file whose name is exactly `<base>` or
/// starts with `<base>.`. Ties are broken by filename, so dated suffixes
/// (which sort chronologically) pick the newest day.
fn resolve_log_path(dir: &std::path::Path, base: &str) -> Option<std::path::PathBuf> {
    let prefix = format!("{}.", base);
    let mut candidates: Vec<(std::time::SystemTime, std::path::PathBuf)> = std::fs::read_dir(dir)
        .ok()?
        .flatten()
        .filter_map(|entry| {
            let name = entry.file_name();
            let name = name.to_string_lossy();
            if name == base || name.starts_with(&prefix) {
                let mtime = entry.metadata().ok()?.modified().ok()?;
                Some((mtime, entry.path()))
            } else {
                None
            }
        })
        .collect();
    // Newest by mtime; tie-break by path so `daemon.log.2026-06-26` wins over
    // `daemon.log.2026-06-25` even if their mtimes are identical.
    candidates.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
    candidates.pop().map(|(_, path)| path)
}

pub fn run(service: &str, follow: bool, lines: usize) -> Result<()> {
    let base = match service {
        "daemon" => "daemon.log",
        "worker" => "worker.log",
        _ => bail!("Unknown service: {}. Use 'daemon' or 'worker'.", service),
    };

    let dir = logs_dir();
    let log_path = match resolve_log_path(&dir, base) {
        Some(path) => path,
        None => {
            println!("No log file found in: {}", dir.display());
            println!("The service may not have started yet.");
            return Ok(());
        }
    };

    if follow {
        let status = Command::new("tail")
            .args([
                "-f",
                "-n",
                &lines.to_string(),
                &log_path.display().to_string(),
            ])
            .status()?;
        if !status.success() {
            bail!("tail command failed");
        }
    } else {
        let output = Command::new("tail")
            .args(["-n", &lines.to_string(), &log_path.display().to_string()])
            .output()?;
        print!("{}", String::from_utf8_lossy(&output.stdout));
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    fn scratch_dir(tag: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!("ah-logs-test-{}-{}", tag, std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn resolves_daily_rotated_daemon_log() {
        let dir = scratch_dir("daemon");
        fs::write(dir.join("daemon.log.2026-06-24"), b"old").unwrap();
        fs::write(dir.join("daemon.log.2026-06-25"), b"new").unwrap();
        let resolved = resolve_log_path(&dir, "daemon.log").unwrap();
        assert_eq!(resolved.file_name().unwrap(), "daemon.log.2026-06-25");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn resolves_plain_worker_log() {
        let dir = scratch_dir("worker");
        fs::write(dir.join("worker.log"), b"w").unwrap();
        let resolved = resolve_log_path(&dir, "worker.log").unwrap();
        assert_eq!(resolved.file_name().unwrap(), "worker.log");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn none_when_no_matching_log() {
        let dir = scratch_dir("none");
        fs::write(dir.join("worker.log"), b"w").unwrap();
        assert!(resolve_log_path(&dir, "daemon.log").is_none());
        let _ = fs::remove_dir_all(&dir);
    }
}
