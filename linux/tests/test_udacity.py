import json
import unittest
from unittest.mock import patch

from fleetlight import actions, mobile_feed, monitor, probe


GATEWAY = "http://127.0.0.1:8765/fleetlight-status"


class UdacityTests(unittest.TestCase):
    def snapshot(self, payload, status=200, spec=GATEWAY):
        details = {}
        with patch("http.client.HTTPConnection") as client:
            connection = client.return_value
            response = connection.getresponse.return_value.__enter__.return_value
            response.status = status
            response.read.return_value = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
            state = probe.service_state("Darwin", spec, details)
            client.assert_called_once_with(probe.udacity_host(spec), 8765, timeout=2)
            connection.request.assert_called_once_with("GET", "/fleetlight-status")
            connection.close.assert_called_once()
            if status == 200:
                response.read.assert_called_once_with(4097)
            else:
                response.read.assert_not_called()
        return {"status": "online", "services": {spec: state}, "service_details": details}

    def test_queue_health_and_selected_reviewer_reach_the_phone(self):
        for server, on, ok, stale, state, detail in [
            ("macmini", False, False, False, "healthy", "Queue off · Mac mini"),
            ("airspiros", False, True, False, "healthy", "Queue off · AirSpiros"),
            ("airspiros", True, True, False, "healthy", "Queue on · AirSpiros"),
            ("macmini", True, False, False, "degraded", "Queue on, needs attention · Mac mini"),
            ("airspiros", False, False, True, "degraded", "Status cache stale · AirSpiros"),
        ]:
            with self.subTest(detail=detail):
                data = self.snapshot(dict(reviewServer=server, on=on, ok=ok, stale=stale))
                self.assertEqual(monitor.service_issues(data), [] if state == "healthy" else ["Udacity Automation: " + detail])
                self.assertEqual(mobile_feed.services(data), [
                    dict(kind="udacity", name="Udacity Automation", state=state, detail=detail)])

    def test_never_guesses_or_forwards_private_content(self):
        spec = "http://192.0.2.5:8765/fleetlight-status"
        for extra in ({}, {"reviewServer": "other-machine"}, {"reviewServer": ["macmini"]}):
            data = self.snapshot(dict(on=True, ok=True, **extra), spec=spec)
            self.assertEqual(mobile_feed.services(data), [
                dict(kind="udacity", name="Udacity Automation", state="healthy", detail="Queue on")])
        with self.assertRaises(ValueError):
            actions.service_restart_script("Darwin", spec)

    def test_no_redirects_or_misleading_success_on_bad_responses(self):
        for payload, status in [({"on": False}, 302), ({"on": False}, 503), (b"bad", 200), ([], 200),
                                ({"on": "false"}, 200), ({"on": True}, 200), ({"on": False, "stale": 0}, 200),
                                (b'{"on":false}' + b' ' * 4096, 200)]:
            data = self.snapshot(payload, status)
            self.assertEqual(mobile_feed.services(data), [
                dict(kind="udacity", name="Udacity Automation", state="stopped", detail="Status endpoint unavailable")])
        with patch("http.client.HTTPConnection.request", side_effect=TimeoutError):
            self.assertEqual(probe.service_state("Darwin", GATEWAY), "stopped")

    def test_other_web_checks_do_not_parse_queue_status(self):
        with patch.object(probe, "url_state", return_value="active") as generic:
            spec = GATEWAY + "/other"
            self.assertEqual(probe.service_state("Linux", spec), "active")
            generic.assert_called_once_with(spec)
            self.assertEqual(mobile_feed.services({"services": {spec: "active"}})[0]["kind"], "service")
