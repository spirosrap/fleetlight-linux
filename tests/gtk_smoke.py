"""Exercise the native widget tree with fictional data under Xvfb."""
from pathlib import Path
import sys
import time
import traceback
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from fleetlight.app import Adw, Fleetlight, GLib, Gtk

app = Fleetlight(demo=True)
failures = []


def find_widget(widget, predicate):
    if predicate(widget):
        return widget
    child = widget.get_first_child()
    while child:
        found = find_widget(child, predicate)
        if found is not None:
            return found
        child = child.get_next_sibling()
    return None


def host_rows():
    rows, index = [], 0
    while True:
        row = app.host_list.get_row_at_index(index)
        if row is None:
            return rows
        # The overview, the Software page, the Timeline and Scheduled jobs have rows of their own above the computers.
        if row.get_selectable() and row.host_id not in ("fleet", "software", "timeline", "scheduled-jobs"):
            rows.append(row.host_id)
        index += 1


def verify():
    try:
        assert app.window is not None
        assert app.summary.get_text() == "4 of 4 online"
        assert "4/4 online" in app.window_title.get_subtitle()
        # The fleet overview is the landing page and lists every computer as a card.
        assert app.selected == "fleet"
        assert app.page_title.get_title() == "Fleet overview"
        assert set(app.overview_widgets) == {h["id"] for h in app.configuration["hosts"]}
        assert host_rows() == ["local", "studio", "server", "lab"]
        # Computers can be reordered; the sidebar, overview and Alt+number follow the saved order.
        assert app.move_host("lab", "local", False)
        assert host_rows() == ["lab", "local", "studio", "server"]
        assert list(app.overview_widgets) == host_rows()
        assert not app.move_host("lab", "lab", True) and not app.move_host("missing", "lab", True)
        app.show_page("lab")
        app.shift_host(-1)
        assert host_rows() == ["lab", "local", "studio", "server"]
        for _ in range(3):
            app.shift_host(1)
        assert host_rows() == ["local", "studio", "server", "lab"]
        app.jump(3)
        assert app.selected == "lab"
        app.show_page("fleet")
        app.show_page("local")
        assert app.selected == "local"
        assert app.page_title.get_title() == "This Computer"
        # Live metrics preserve full receipts and leave remote hosts alone.
        local = app.configuration["hosts"][0]
        from fleetlight.probe import collect_metrics
        metrics = collect_metrics()
        original = dict(app.snapshots["local"])
        remote = dict(app.snapshots["studio"])
        app.receive_local_metrics([local], metrics)
        assert app.snapshots["local"]["metrics_checked_at"] == metrics["metrics_checked_at"]
        assert app.snapshots["local"]["services"] == original["services"]
        assert app.snapshots["studio"] == remote
        app.receive(original)
        assert app.snapshots["local"]["metrics_checked_at"] == metrics["metrics_checked_at"]
        app.receive_local_metrics([local], dict(metrics, metrics_checked_at=0))
        assert app.snapshots["local"]["metrics_checked_at"] == metrics["metrics_checked_at"]
        # A bar restart (the tray goes away and comes back) keeps a hidden window hidden;
        # a tray that stays away shows it.
        app.tray_changed(True)
        app.window.set_visible(False)
        app.tray_changed(False)
        assert app.tray_grace and not app.window.get_visible()
        app.tray_changed(True)
        assert not app.tray_grace and not app.window.get_visible()
        app.tray_changed(False)
        GLib.source_remove(app.tray_grace)
        app.tray_gone()
        assert app.window.get_visible() and not app.in_tray and not app.tray_grace
        # A service that stopped after an update names the update on its row and in the alert.
        saved_services, saved_snapshot = list(local["services"]), dict(app.snapshots["local"])
        local["services"] = ["tailscaled", "user:app-dev.lizardbyte.app.Sunshine.service", "http://127.0.0.1:1/?a=1&b=2"]
        app.snapshots["local"] = dict(app.snapshots["local"], services={"tailscaled": "active",
            "user:app-dev.lizardbyte.app.Sunshine.service": "failed", "http://127.0.0.1:1/?a=1&b=2": "unreachable"},
            service_regressions={"user:app-dev.lizardbyte.app.Sunshine.service": {
                "reason": "packages", "at": 1793301228.0, "changes": ["sunshine 1 → 2"], "count": 1}},
            os="Linux", memory_filesystems=[{"mount": "/run/user/1000", "total": 2**31, "free": 2**26, "percent": 97}])
        app.selected = "local"
        app.render_detail()
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "Sunshine"
                           and "Stopped after the package update" in w.get_subtitle())
        assert find_widget(app.content, lambda w: isinstance(w, Gtk.Button) and w.get_label() == "Restart")
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "/run/user/1000")
        local["services"].append("port:5055")
        saved_optional = local.get("optional_services")
        local["optional_services"] = ["port:5055"]
        app.snapshots["local"]["services"]["port:5055"] = "not listening"
        app.render_detail()
        port = find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "port 5055")
        assert port is not None and "Optional" in port.get_subtitle()
        assert find_widget(port, lambda w: isinstance(w, Gtk.Label) and w.get_text() == "not listening"
                           and w.has_css_class("muted"))
        gateway = "http://127.0.0.1:8765/fleetlight-status"
        local["services"].append(gateway)
        app.snapshots["local"]["services"][gateway] = "degraded"
        app.snapshots["local"]["service_details"] = {gateway: "Status cache stale · AirSpiros"}
        app.render_detail()
        automation = find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "Udacity Automation")
        assert automation and automation.get_subtitle() == "Status cache stale · AirSpiros"
        assert not find_widget(automation, lambda w: isinstance(w, Gtk.Button) and w.get_label() == "Restart")
        if saved_optional is None:
            local.pop("optional_services")
        else:
            local["optional_services"] = saved_optional
        app.selected = "fleet"
        app.render_detail()
        local["services"], app.snapshots["local"] = saved_services, saved_snapshot
        # Activity, pressure and stability sections on a streaming Linux computer.
        app.selected = "lab"
        lab_host = next(h for h in app.configuration["hosts"] if h["id"] == "lab")
        app.render_detail()
        for title in ("Activity", "Pressure", "Stability"):
            assert find_widget(app.content, lambda w, t=title: isinstance(w, Adw.PreferencesGroup) and w.get_title() == t), title
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "Sunshine stream")
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "Crashed programs")
        # Each crashed program says what it was running and where it was started.
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "python3"
                           and "python3 train.py --epochs 40" in w.get_subtitle() and "login session" in w.get_subtitle())
        assert "Streaming to Moonlight" in app.host_footnote("lab", app.snapshots["lab"])
        # A crash today alerts until it is dismissed; the dismissal hides it from the alert and the row.
        saved_lab = dict(app.snapshots["lab"])
        app.snapshots["lab"] = dict(saved_lab, crashes=dict(saved_lab["crashes"], items=[{"at": time.time() - 60, "name": "python3", "signal": 11}]))
        app.render_detail()
        dismiss = find_widget(app.content, lambda w: isinstance(w, Gtk.Button) and w.get_label() == "Dismiss crashes")
        assert dismiss is not None
        dismiss.emit("clicked")
        assert not any("crashed" in item for item in app.host_state(lab_host)[4])
        assert find_widget(app.content, lambda w: isinstance(w, Gtk.Button) and w.get_label() in ("Dismiss", "Dismiss crashes")) is None
        app.snapshots["lab"] = saved_lab
        app.crash_acks.pop("lab", None)
        app.selected = "studio"
        app.render_detail()
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "Memory pressure")
        # The Timeline lists what happened by day, marks where the last look ended and filters by kind.
        app.selected = "timeline"
        app.render_detail()
        assert app.page_title.get_title() == "Timeline"
        assert find_widget(app.content, lambda w: isinstance(w, Adw.PreferencesGroup) and w.get_title() == "Today")
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and "python3 crashed" in w.get_title())
        assert find_widget(app.content, lambda w: isinstance(w, Gtk.Label) and w.get_text().startswith("YOU WERE HERE UNTIL"))
        app.timeline_filter = "crash"
        app.render_detail()
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and "jupyter-lab crashed" in w.get_title())
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and "packages updated" in w.get_title()) is None
        app.timeline_filter = "all"
        # Scheduled jobs: the failing backup first, the long run marked, the system's own jobs listed on request.
        app.show_page("scheduled-jobs")
        assert app.page_title.get_title() == "Scheduled jobs"
        assert find_widget(app.content, lambda w: isinstance(w, Gtk.ToggleButton) and w.get_label() == "Custom jobs")
        assert find_widget(app.content, lambda w: isinstance(w, Gtk.Label) and w.get_text() == "1 scheduled job is failing")
        assert find_widget(app.content, lambda w: isinstance(w, Adw.PreferencesGroup) and w.get_title() == "Failing")
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "Home Server · Nightly database dump")
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and "Running much longer than usual" in w.get_subtitle())
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "Daily man-db regeneration") is None
        app.jobs_show_all = True
        app.render_detail()
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "Daily man-db regeneration")
        app.jobs_show_all = False
        assert "Scheduled job failed: Nightly database dump" in app.host_state(next(h for h in app.configuration["hosts"] if h["id"] == "server"))[4]
        app.show_page("server")
        assert find_widget(app.content, lambda w: isinstance(w, Adw.PreferencesGroup) and w.get_title() == "Scheduled jobs")
        assert find_widget(app.content, lambda w: isinstance(w, Gtk.CheckButton) and w.get_label() == "Warn when it fails")
        assert find_widget(app.content, lambda w: isinstance(w, Adw.ExpanderRow) and w.get_title() == "4 more from the system")
        app.selected = "fleet"
        app.render_detail()
        assert find_widget(app.content, lambda w: isinstance(w, Gtk.Button) and w.get_label() == "Open timeline")
        # Coming back to the computer after a while starts the summary; a locked screen is not coming back.
        saved_catch_up = (app.last_here, app.catch_up_from, app.catch_up_at)
        app.last_here, app.catch_up_from = 1000.0, None
        app.note_presence({"status": "online", "presence": {"locked": True}}, 5000.0)
        assert app.catch_up_from is None and app.last_here == 1000.0
        app.note_presence({"status": "online", "presence": {"locked": False, "displays_off": False}}, 5000.0)
        assert app.catch_up_from == 1000.0 and app.last_here == 5000.0 and app.catching_up(5060.0) == 1000.0
        app.note_presence({"status": "online", "presence": {}}, 5060.0)
        assert app.catch_up_from == 1000.0 and app.last_here == 5060.0
        assert app.catching_up(5000.0 + 3 * 3600) is None
        app.last_here, app.catch_up_from, app.catch_up_at = saved_catch_up
        app.selected = "fleet"
        app.render_detail()
        app.selected = "local"
        app.search.set_text("Studio")
        app.populate_hosts()
        assert app.selected == "studio"
        app.search.set_text("")
        app.populate_hosts()
        app.attention.set_active(True)
        # Only the computer with package updates waiting (and the failing backup) needs attention in the demo fleet.
        assert host_rows() == ["server"], {ident: app.host_state(next(h for h in app.configuration["hosts"] if h["id"] == ident))[4]
                                           for ident in host_rows()}
        assert app.selected == "fleet"
        app.attention.set_active(False)
        assert host_rows()
        parent = Gtk.Box()
        app.update_row(parent, app.configuration["hosts"][0], "cli", "Codex CLI", "1.0.0", "utilities-terminal-symbolic")
        button = find_widget(parent, lambda w: isinstance(w, Gtk.Button) and w.get_label() == "Update")
        assert button is not None
        assert not button.get_sensitive()
        assert app.app_updates["local"]["cli"]["state"] == "available"
        app.update_row(parent, app.configuration["hosts"][0], "agy", "Antigravity CLI", None, "utilities-terminal-symbolic")
        agy_row = find_widget(parent, lambda w: isinstance(w, Adw.ActionRow) and w.get_title() == "Antigravity CLI")
        assert agy_row is not None and "Up to date · native" in agy_row.get_subtitle(), agy_row and agy_row.get_subtitle()
        assert "Update all Codex CLI" in app.batch_buttons["cli"].get_label()
        assert "Update all Antigravity CLI" in app.batch_buttons["agy"].get_label()
        assert "Update all OpenCode" in app.batch_buttons["opencode"].get_label()
        assert "Update all Grok CLI" in app.batch_buttons["grok"].get_label()
        assert "Update all Grok Bot" in app.batch_buttons["grokbot"].get_label()
        assert "Update all ChatGPT" in app.batch_buttons["desktop"].get_label()
        assert "Update all Linux packages" in app.batch_buttons["system"].get_label()
        assert "Restart required computers" in app.batch_buttons["restart"].get_label()
        assert not app.batch_buttons["cli"].get_sensitive()
        # Old failures are collapsed history, and dismissal survives a restart without deleting logs.
        import json, os, tempfile
        from unittest.mock import patch
        receipt = {"id": "b" * 32, "kind": "desktop", "state": "failed", "phase": "Old package failure", "log": "Original failure log"}
        app.last_jobs["local"] = receipt
        history = Gtk.Box()
        app.update_history(history, local)
        expander = history.get_first_child()
        assert isinstance(expander, Gtk.Expander) and not expander.get_expanded()
        assert expander.get_label() == "What changed"
        # Live metric refreshes update the existing widgets without rebuilding the page.
        def find_history(widget):
            return find_widget(widget, lambda w: isinstance(w, Gtk.Expander))
        app.selected = "local"
        app.render_detail()
        opened = find_history(app.content)
        opened.set_expanded(True)
        app.receive_local_metrics([local], dict(metrics, metrics_checked_at=metrics["metrics_checked_at"] + 10))
        refreshed = find_history(app.content)
        assert refreshed is opened and refreshed.get_expanded()
        app.metric_widgets["disk"].set_value(0.01, "1%", animate=False)
        app.receive_local_metrics([local], dict(metrics, disk_percent=42, metrics_checked_at=metrics["metrics_checked_at"] + 20))
        assert app.metric_widgets["disk"].get_text() == "42%"
        refreshed.set_expanded(False)
        app.receive_updates("local", app.app_updates["local"])
        assert not find_history(app.content).get_expanded()
        # A package the update check holds back is listed under Linux updates with its reason.
        previous_system = app.app_updates["local"].get("system")
        app.app_updates["local"]["system"] = {"state": "current", "detail": "0 package updates · 1 held back", "held": [
            {"name": "python312", "change": "python312 3.12.16-1 -> 3.12.16-2", "reason": "needs openssl-3, which the repositories here do not have yet"}]}
        app.render_detail()
        held_row = find_widget(app.content, lambda w: isinstance(w, Adw.ActionRow) and "held back" in (w.get_title() or ""))
        assert held_row is not None and held_row.get_title().startswith("python312 3.12.16-1 → 3.12.16-2")
        assert held_row.get_subtitle().startswith("Needs openssl-3")
        if previous_system is None:
            del app.app_updates["local"]["system"]
        else:
            app.app_updates["local"]["system"] = previous_system
        app.render_detail()
        # One choice for every computer: opening it here opens it on the next page too, and closing it there sticks.
        find_history(app.content).set_expanded(True)
        app.last_jobs["studio"] = dict(receipt)
        app.selected = "studio"
        app.render_detail()
        assert find_history(app.content).get_expanded()
        find_history(app.content).set_expanded(False)
        app.selected = "local"
        app.render_detail()
        assert not find_history(app.content).get_expanded()
        find_history(app.content).set_expanded(True)
        app.last_jobs["local"] = dict(receipt, id="c" * 32)
        app.render_detail()
        assert find_history(app.content).get_expanded()
        app.last_jobs["local"] = receipt
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / "fleetlight"
            state.mkdir()
            app.journal_path = state / "update-controller.json"
            app.dismiss_update_result("local")
            with patch.dict(os.environ, {"XDG_STATE_HOME": directory}):
                restored = Fleetlight()
            assert restored.last_jobs["local"]["dismissed"] is True
            assert restored.what_changed_expanded is None
            app.demo = False
            app.ui_state_path = state / "ui-state.json"
            find_history(app.content).set_expanded(False)
            find_history(app.content).set_expanded(True)
            find_history(app.content).set_expanded(False)
            app.demo = True
            with patch.dict(os.environ, {"XDG_STATE_HOME": directory}):
                assert Fleetlight().what_changed_expanded is False
            assert restored.last_jobs["local"]["log"] == receipt["log"]
            assert restored.last_jobs["local"]["state"] == "failed"
            history = Gtk.Box()
            app.update_history(history, local)
            assert history.get_first_child().get_label() == "What changed"
            app.last_jobs["local"] = receipt
            with patch.object(app, "persist_jobs", side_effect=OSError("fixture")):
                app.dismiss_update_result("local")
            assert not app.last_jobs["local"].get("dismissed")
        app.last_jobs.clear()
        # Drive the real queue state machine with fake jobs: no SSH or installation.
        from fleetlight import updates
        pending, _ = updates.batch_candidates(app.configuration["hosts"], app.snapshots, app.app_updates, "cli")
        # Include enough fictional computers to test queue refill beyond three slots.
        import copy, uuid
        template = pending[0]
        for i in range(4):
            item = copy.deepcopy(template)
            item["host"]["id"] = "parallel-fixture-" + str(i)
            item["host"]["name"] = "Parallel fixture " + str(i)
            app.configuration["hosts"].append(item["host"])
            app.snapshots[item["host"]["id"]] = dict(app.snapshots[template["host"]["id"]], id=item["host"]["id"])
            app.app_updates[item["host"]["id"]] = {"cli": item["checked"]}
            pending.append(item)
        launched = []
        app.persist_jobs = lambda: None
        app.check = lambda *a, **k: None
        def fake_start(host, kind, checked, from_batch=False):
            ident = uuid.uuid4().hex
            launched.append(host["id"])
            app.active_jobs[ident] = {"id": ident, "host": host, "kind": kind, "state": "running"}
            return ident
        app.begin_update = fake_start
        app.begin_batch("cli", pending)
        assert len(launched) == 3 and len(app.active_jobs) == 3
        app.render_batch()
        assert "3 running:" in app.batch_label.get_text()
        assert app.banner.get_button_label() == "Stop queued updates"
        # A new controller restores every running job and the remaining queue.
        import json, os, tempfile
        from unittest.mock import patch
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / "fleetlight"
            state.mkdir()
            (state / "update-controller.json").write_text(json.dumps({"active_jobs": app.active_jobs, "batch": app.batch, "last_jobs": {}}))
            with patch.dict(os.environ, {"XDG_STATE_HOME": directory}):
                recovered = Fleetlight()
            assert recovered.active_jobs == app.active_jobs
            assert len(recovered.batch["pending"]) == len(pending) - 3
        # A later job finishes first; the queue fills its slot immediately.
        app.receive_job(next(reversed(app.active_jobs)), {"state": "succeeded", "phase": "Verified"})
        assert len(launched) == 4 and len(app.active_jobs) == 3
        app.receive_job(next(iter(app.active_jobs)), {"state": "failed", "phase": "Fixture failure"})
        assert len(launched) == 4 and len(app.active_jobs) == 2
        assert not app.batch["pending"] and "Fixture failure" in app.batch["stopped"]
        for ident in list(app.active_jobs):
            app.receive_job(ident, {"state": "succeeded", "phase": "Verified"})
        assert not app.active_jobs and not app.batch["running"]
        app.begin_batch("cli", pending)
        before_cancel = len(launched)
        app.cancel_batch()
        assert len(app.active_jobs) == 3 and not app.batch["pending"]
        for ident in list(app.active_jobs):
            app.receive_job(ident, {"state": "succeeded", "phase": "Verified"})
        assert len(launched) == before_cancel and not app.batch["running"]
        launched.clear()
        app.begin_batch("cli", pending, automatic=True)
        assert len(launched) == 3 and app.batch.get("automatic")
        app.receive_job(next(iter(app.active_jobs)), {"state": "failed", "phase": "Auto fixture failure"})
        assert len(launched) == 4 and len(app.active_jobs) == 3
        assert "Continuing after" in app.batch["stopped"]
        app.cancel_batch()
        for ident in list(app.active_jobs):
            app.receive_job(ident, {"state": "succeeded", "phase": "Verified"})
        assert len(launched) == 4 and not app.batch["pending"] and not app.active_jobs
        app.configuration["auto_updates"] = True
        before = list(launched)
        app.maybe_auto_update()
        assert launched == before
        host_id = app.configuration["hosts"][0]["id"]
        app.pending_restarts[host_id] = {"name": "Fixture", "boot_id": "old-boot"}
        snapshot = dict(app.snapshots[host_id], id=host_id, boot_id="old-boot", status="online")
        app.receive(snapshot)
        assert host_id in app.pending_restarts
        app.receive(dict(snapshot, boot_id="new-boot"))
        assert host_id not in app.pending_restarts
        assert app.app_updates[host_id]["restart"]["detail"].startswith("Restart verified")
        # A restart done by hand retires a request recorded on the earlier boot.
        app.app_updates[host_id]["restart"] = {"state": "available", "boot_id": "new-boot", "detail": "The operating system requests a restart"}
        app.receive(dict(snapshot, boot_id="new-boot"))
        assert app.app_updates[host_id]["restart"]["state"] == "available"
        app.receive(dict(snapshot, boot_id="third-boot"))
        assert app.app_updates[host_id]["restart"]["state"] == "current"
        assert app.app_updates[host_id]["restart"]["boot_id"] == "third-boot"
        assert host_id not in app.pending_restarts
        # Live local metrics also update the overview cards in place.
        app.show_page("fleet")
        assert app.selected == "fleet"
        app.receive_local_metrics([local], dict(metrics, disk_percent=57, metrics_checked_at=metrics["metrics_checked_at"] + 30))
        assert app.overview_widgets["local"]["disk"].get_text() == "57%"
        # A failed quota refresh keeps the last good reading and explains why it is stale.
        app.receive_agents({"claude": {"id": "claude", "name": "Claude", "state": "ok", "remaining_percent": 88, "detail": "88% weekly"}})
        assert app.agent_usage["claude"]["remaining_percent"] == 88 and "stale" not in app.agent_usage["claude"]
        app.receive_agents({"claude": {"id": "claude", "name": "Claude", "state": "unavailable", "detail": "rate limited"}})
        assert app.agent_usage["claude"]["remaining_percent"] == 88 and app.agent_usage["claude"]["stale"] == "rate limited"
        app.settings()
        app.add_computer()
        app.show_shortcuts()
        app.show_about()
        assert len(app.get_windows()) >= 1
        print("GTK smoke test passed: overview, UI, parallel batch queue, failure stop, cancellation and recovery")
    except Exception:
        failures.append(traceback.format_exc())
    finally:
        app.quit()
    return GLib.SOURCE_REMOVE


GLib.timeout_add_seconds(2, verify)
app.run([sys.argv[0]])
if failures:
    print("\n".join(failures), file=sys.stderr)
    sys.exit(1)
