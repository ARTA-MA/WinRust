"""Run from upstream checkout AFTER applying strict native test fixture, BEFORE git diff."""
from pathlib import Path
p=Path('plugins/topbar/src/issue838_smoke.rs')
s=p.read_text()
a=s.index('    let mut _child = KillOnDrop(Command::new(std::env::current_exe().unwrap())')
b=s.index('    unsafe {\n        let (app, edit) = marker;',a)
spawn=s[a:b]
spawn=spawn.replace('let mut _child', 'let child').replace('.env(IPC, &dir)', '.env(IPC, dir)')
spawn=spawn.replace('    let marker = ', '    let (app, edit) = ')
func='fn spawn_companion(dir: &std::path::Path) -> (KillOnDrop, HWND, HWND) {\n'+spawn+'    (child, app, edit)\n}\n\n'
s=s[:a]+'    let (_child, app, edit) = spawn_companion(&dir);\n'+s[b:]
s=s.replace('        let (app, edit) = marker;\n', '')
needle='#[test]\n#[ignore = "diagnostic fixture; run explicitly on a disposable windows-latest runner"]\nfn native_picker()'
assert s.count(needle)==1
s=s.replace(needle,func+'''fn language_requests(dir: &std::path::Path) -> usize {
    std::fs::read_to_string(dir.join("messages.log")).unwrap_or_default()
        .lines().filter(|line| line.contains("msg=0x50 ")).count()
}

'''+needle)
needle='''        DestroyWindow(bar);
        assert_eq!(retained, want, "selected layout reverted or was not applied after foreground returned");'''
assert s.count(needle)==1
s=s.replace(needle,'''        assert_eq!(retained, want, "selected layout reverted or was not applied after foreground returned");

        // A second process becomes foreground between selection and the timer.
        // No layout message should be sent to either process after that.
        let other_dir = dir.join("other");
        std::fs::create_dir(&other_dir).unwrap();
        let _other_log = Diagnostics(other_dir.clone());
        let (_other, other_app, _) = spawn_companion(&other_dir);
        force_fg(app);
        assert!(wait_for(|| (GetForegroundWindow() == app).then_some(())).is_some(), "could not re-activate original app");
        SendMessageW(app, RESET_LAYOUT, 0, before as LPARAM);
        assert!(wait_for(|| (GetKeyboardLayout(tid) == before).then_some(())).is_some(), "could not reset layout before cancellation case");
        let target_requests = language_requests(&dir);
        let other_requests = language_requests(&other_dir);
        lang::lang_menu(bar);
        let (cancel_panel, clicked) = fly::issue838_click_language_row(index);
        assert!(clicked, "test could not invoke picker selection for focus-change case");
        force_fg(other_app);
        assert!(wait_for(|| (GetForegroundWindow() == other_app && IsWindow(cancel_panel) == 0).then_some(())).is_some(),
            "companion did not naturally regain foreground after the other app took focus");
        let settled = Instant::now();
        while settled.elapsed() < Duration::from_millis(800) {
            pump_messages();
            std::thread::sleep(Duration::from_millis(15));
        }
        assert_eq!(GetForegroundWindow(), other_app);
        assert_eq!(language_requests(&dir), target_requests, "a stale choice reached the original app");
        assert_eq!(language_requests(&other_dir), other_requests, "a stale choice reached the new foreground app");
        eprintln!("No language request reached either app after the foreground changed");
        DestroyWindow(bar);''')
p.write_text(s)
