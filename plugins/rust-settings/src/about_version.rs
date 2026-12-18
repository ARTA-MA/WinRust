//! Version shown in Settings → About. This is informational; it does not change the updater's retry markers.

fn components(s: &str) -> Option<Vec<u64>> {
    s.strip_prefix('v').unwrap_or(s).split('.').map(|p| p.parse().ok()).collect()
}

pub(super) fn display(recorded: Option<&str>, registered: Option<&str>) -> String {
    let recorded = recorded.map(str::trim).filter(|s| !s.is_empty());
    let registered = registered.map(str::trim).filter(|s| !s.is_empty());
    // Manual installs update the registry; automatic updates advance version.txt.
    let chosen = match (recorded, registered) {
        (Some(file), Some(reg)) if components(file).zip(components(reg)).is_some_and(|(file, reg)| reg > file) => Some(reg),
        (Some(file), _) => Some(file),
        (None, reg) => reg,
    };
    match chosen {
        Some(s) if s.starts_with('v') => s.to_string(),
        Some(s) => format!("v{s}"),
        None => "-".into(),
    }
}

#[cfg(test)]
mod tests {
    use super::display;

    #[test]
    fn manual_install_can_be_newer_than_update_marker() {
        assert_eq!(display(Some("v0.8.4"), Some("0.8.5")), "v0.8.5");
        assert_eq!(display(Some("v0.8.9"), Some("0.8.10")), "v0.8.10");
    }

    #[test]
    fn automatic_update_can_be_newer_than_registry() {
        assert_eq!(display(Some("v0.10.0\n"), Some("0.9.9")), "v0.10.0");
    }

    #[test]
    fn falls_back_when_metadata_is_missing_or_blank() {
        assert_eq!(display(None, Some("  v0.8.5  ")), "v0.8.5");
        assert_eq!(display(Some(" "), Some("0.8.5")), "v0.8.5");
        assert_eq!(display(Some("v0.8.4"), None), "v0.8.4");
        assert_eq!(display(None, Some(" ")), "-");
    }

    #[test]
    fn keeps_marker_when_versions_cannot_be_compared() {
        assert_eq!(display(Some("v0.8.5"), Some("unknown")), "v0.8.5");
    }
}
