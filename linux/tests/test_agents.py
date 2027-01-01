import json
import time
import unittest
from unittest import mock

from fleetlight import agents, config


class AgentQuotaTests(unittest.TestCase):
    def test_defaults_enable_every_agent_but_google_ai(self):
        # Google AI is read through the Antigravity CLI, which most computers lack, so it waits to be switched on.
        expected = {"codex": True, "cursor": True, "claude": True, "google": False}
        self.assertEqual(config.enabled_agents(config.default_config()), expected)
        self.assertEqual(config.enabled_agents({"version": 1, "hosts": []}), expected)

    def test_agent_toggles_are_validated(self):
        value = config.default_config()
        value["agents"] = {"codex": False, "cursor": True}
        self.assertEqual(config.enabled_agents(config.validate(value)),
                         {"codex": False, "cursor": True, "claude": True, "google": False})
        value["agents"] = {"claude": False, "google": True}
        self.assertEqual(config.enabled_agents(config.validate(value)), {"codex": True, "cursor": True, "claude": False, "google": True})
        value["agents"] = {"gemini": True}
        with self.assertRaises(ValueError):
            config.validate(value)

    def test_codex_remaining_ignores_account_identity(self):
        windows = agents.summarize_codex({
            "primary": {"usedPercent": 75, "windowDurationMins": 10080, "resetsAt": 0},
            "secondary": None,
            "planType": "pro",
            "accountId": "should-not-be-read",
        })
        self.assertEqual(windows[0]["remaining_percent"], 25)
        self.assertEqual(windows[0]["label"], "weekly")
        self.assertNotIn("accountId", str(windows))

    def test_codex_reset_keeps_countdown_and_shows_the_day(self):
        reset = time.time() + 3 * 86400 + 12 * 3600
        windows = agents.summarize_codex({
            "primary": {"usedPercent": 40, "windowDurationMins": 10080, "resetsAt": reset},
        })
        self.assertTrue(windows[0]["reset"].startswith("3d "))
        self.assertEqual(windows[0]["reset_day"], time.strftime("%a %d %b %H:%M", time.localtime(reset)))
        self.assertEqual(agents.format_codex_window(windows[0]),
                         f"60% weekly · {windows[0]['reset']} · {windows[0]['reset_day']}")
        remaining, detail = agents.summarize_cursor({
            "planUsage": {"totalPercentUsed": 5.0},
            "billingCycleEnd": reset,
        })
        self.assertEqual(remaining, 95)
        self.assertIn("95% remaining this period", detail)
        self.assertIn(windows[0]["reset"], detail)
        self.assertNotIn(windows[0]["reset_day"], detail)

    def test_cursor_remaining_uses_plan_percent(self):
        remaining, detail = agents.summarize_cursor({
            "planUsage": {"includedSpend": 2000, "limit": 2000, "totalPercentUsed": 5.0, "email": "hidden"},
            "billingCycleEnd": "1792330885000",
        })
        self.assertEqual(remaining, 95)
        self.assertIn("95% remaining", detail)
        self.assertNotIn("hidden", detail)
        remaining, _ = agents.summarize_cursor({"planUsage": {"totalPercentUsed": 41}})
        self.assertEqual(remaining, 59)

    def test_claude_windows_use_utilization(self):
        reset = time.time() + 3 * 86400 + 3600
        stamp = time.strftime("%Y-%m-%dT%H:%M:%S+00:00", time.gmtime(reset))
        windows = agents.summarize_claude({
            "five_hour": {"utilization": 12.4, "resets_at": stamp},
            "seven_day": {"utilization": 40.0, "resets_at": None},
            "seven_day_opus": None,
            "extra_usage": {"utilization": 99.0},
        })
        self.assertEqual([(item["label"], item["remaining_percent"]) for item in windows], [("5h", 88), ("weekly", 60)])
        self.assertTrue(windows[0]["reset"].startswith("3d "))
        self.assertEqual(windows[1]["reset"], "")
        self.assertEqual(agents.summarize_claude({"five_hour": {"utilization": None}}), [])
        self.assertEqual(agents.summarize_claude(None), [])

    def test_claude_model_scoped_limits_become_windows(self):
        windows = agents.summarize_claude({
            "five_hour": {"utilization": 11.0, "resets_at": None},
            "seven_day": {"utilization": 1.0, "resets_at": None},
            "seven_day_opus": {"utilization": 5.0, "resets_at": None},
            "limits": [
                {"kind": "session", "group": "session", "percent": 11, "scope": None},
                {"kind": "weekly_all", "group": "weekly", "percent": 1, "scope": None},
                {"kind": "weekly_scoped", "group": "weekly", "percent": 2,
                 "resets_at": "2026-10-15T15:00:00+00:00",
                 "scope": {"model": {"id": None, "display_name": "Fable"}, "surface": None}},
                {"kind": "weekly_scoped", "group": "weekly", "percent": 5,
                 "scope": {"model": {"id": None, "display_name": "Opus"}, "surface": None}},
                {"kind": "weekly_scoped", "group": "weekly", "percent": 7, "scope": {"surface": "cowork"}},
                "junk",
            ],
        })
        self.assertEqual([(item["label"], item["remaining_percent"]) for item in windows],
                         [("5h", 89), ("weekly", 99), ("weekly Opus", 95), ("weekly Fable", 98)])
        self.assertTrue(windows[3]["reset_day"])

    def test_claude_expired_sign_in_is_not_refreshed(self):
        credentials = {"accessToken": "secret", "expiresAt": (time.time() - 60) * 1000, "subscriptionType": "pro"}
        original = agents.claude_credentials
        agents.claude_credentials = lambda: credentials
        try:
            result = agents.collect_claude()
        finally:
            agents.claude_credentials = original
        self.assertEqual(result["state"], "unavailable")
        self.assertNotIn("secret", str(result))

    def test_claude_collector_prefers_the_configured_billing_day(self):
        credentials = {"accessToken": "secret", "expiresAt": (time.time() + 3600) * 1000, "subscriptionType": "max"}
        payload = {"five_hour": {"utilization": 10, "resets_at": "2026-10-20T03:19:59Z"}}
        response = mock.MagicMock()
        response.__enter__.return_value.read.return_value = json.dumps(payload).encode()
        profile = dict(agents.claude_profile)
        agents.claude_profile.update(at=time.time(), plan="Max 5x $100", token="secret", status="active", attempted_at=time.time(),
                                     renewal={"at": 1.0, "ends": False, "estimated": True})
        try:
            with mock.patch.object(agents, "claude_credentials", lambda: credentials), \
                    mock.patch.object(agents.urllib.request, "urlopen", return_value=response):
                guessed = agents.collect_claude()
                configured = agents.collect_claude(billing_day=18)
        finally:
            agents.claude_profile.update(profile)
        self.assertEqual(guessed["renewal"], {"at": 1.0, "ends": False, "estimated": True})
        self.assertEqual(configured["renewal"], agents.claude_configured_renewal(18, time.time()))
        self.assertNotIn("estimated", configured["renewal"])

    def test_canceled_profile_replaces_paid_plan_during_usage_backoff(self):
        credentials = {"accessToken": "test", "subscriptionType": "max", "rateLimitTier": "default_claude_max_5x"}
        profile = {"organization": {"organization_type": "claude_free", "subscription_status": "canceled"}}
        def reply(request, timeout):
            if request.full_url == agents.CLAUDE_PROFILE:
                response = mock.MagicMock()
                response.__enter__.return_value.read.return_value = json.dumps(profile).encode()
                return response
            raise agents.urllib.error.HTTPError(request.full_url, 429, "limited", {}, None)
        with mock.patch.object(agents, "claude_credentials", return_value=credentials), \
                mock.patch.dict(agents.claude_profile, {"at": 0}), \
                mock.patch.object(agents.urllib.request, "urlopen", side_effect=reply):
            result = agents.collect_claude(billing_day=9)
        self.assertEqual((result["plan"], result["subscription_status"]), ("Free", "canceled"))
        self.assertTrue(result["plan_checked_at"] and result["rate_limited"])
        self.assertIsNone(result["remaining_percent"])
        self.assertNotIn("renewal", result)

    def test_claude_usage_is_checked_rarely_and_backs_off_when_rate_limited(self):
        calls = []
        replies = [dict(agents.unavailable("claude", "Claude usage is rate limited"), rate_limited=True)] * 4
        replies.append({"id": "claude", "name": "Claude", "state": "ok", "remaining_percent": 80, "detail": ""})
        original, schedule = agents.COLLECTORS["claude"], dict(agents.claude_schedule)
        agents.COLLECTORS["claude"] = lambda: calls.append(1) or dict(replies[len(calls) - 1])
        agents.claude_schedule.update(next=0.0, delay=agents.CLAUDE_INTERVAL)
        try:
            first = agents.collect(["claude"])["claude"]
            self.assertIn("retrying in 10 min", first["detail"])
            self.assertEqual(agents.collect(["claude"]), {})
            delays = []
            for _ in range(4):
                agents.claude_schedule["next"] = 0.0
                agents.collect(["claude"])
                delays.append(agents.claude_schedule["delay"])
        finally:
            agents.COLLECTORS["claude"] = original
            agents.claude_schedule.clear()
            agents.claude_schedule.update(schedule)
        self.assertEqual(len(calls), 5)
        self.assertEqual(delays, [1200, 1800, 1800, agents.CLAUDE_INTERVAL])

    def test_cursor_plan_name(self):
        self.assertEqual(agents.cursor_plan_name({"planInfo": {"planName": "Pro", "price": "$20/mo"}}), "Pro $20")
        self.assertEqual(agents.cursor_plan_name({"planInfo": {"planName": "Ultra"}}), "Ultra")
        self.assertIsNone(agents.cursor_plan_name({"planInfo": {"planName": "  "}}))
        self.assertIsNone(agents.cursor_plan_name({"planInfo": None}))
        self.assertIsNone(agents.cursor_plan_name([]))
        # A Cursor plan sold as a tier of The X Subscription (October 2026) is named by the subscription.
        merged = {"planInfo": {"planName": "Premium", "price": ""}, "isMerged": True}
        self.assertEqual(agents.cursor_plan_name(merged), "X Subscription Premium")
        self.assertEqual(agents.cursor_plan_name({**merged, "planInfo": {"planName": "super"}}), "X Subscription Super")
        self.assertEqual(agents.cursor_plan_name({**merged, "isMerged": False}), "Premium")
        self.assertEqual(agents.cursor_plan_name({**merged, "planInfo": {"planName": "Ultra", "price": "$200/mo"}}), "Ultra $200")

    def test_cursor_window_label_follows_the_plan_period(self):
        self.assertEqual(agents.cursor_window_label({"planInfo": {"includedUsagePeriod": "INCLUDED_USAGE_PERIOD_WEEKLY"}}), "weekly")
        self.assertEqual(agents.cursor_window_label({"planInfo": {"includedUsagePeriod": "INCLUDED_USAGE_PERIOD_DAILY"}}), "daily")
        self.assertEqual(agents.cursor_window_label({"planInfo": {"includedUsagePeriod": "INCLUDED_USAGE_PERIOD_MONTHLY"}}), "monthly")
        self.assertEqual(agents.cursor_window_label({"planInfo": {"includedUsagePeriod": "INCLUDED_USAGE_PERIOD_5_HOUR"}}), "5h")
        self.assertEqual(agents.cursor_window_label({"planInfo": {"includedUsageWindowMins": 300}}), "5h")
        self.assertEqual(agents.cursor_window_label({"planInfo": {"includedUsageWindowMins": 10080}}), "weekly")
        self.assertEqual(agents.cursor_window_label({"planInfo": {"includedUsagePeriod": "INCLUDED_USAGE_PERIOD_UNSPECIFIED"}}), "period")
        self.assertEqual(agents.cursor_window_label({"planInfo": {"planName": "Pro"}}), "period")
        self.assertEqual(agents.cursor_window_label(None), "period")

    def test_cursor_summary_names_the_plan_window(self):
        reset = time.time() + 6 * 86400 + 23 * 3600 + 60
        usage = {"planUsage": {"totalPercentUsed": 0}, "billingCycleEnd": str(int(reset * 1000))}
        plan = {"planInfo": {"planName": "Premium", "price": "", "billingCycleEnd": str(int((reset + 24 * 86400) * 1000)),
                             "includedUsagePeriod": "INCLUDED_USAGE_PERIOD_WEEKLY", "includedUsageResetsAt": str(int(reset * 1000))}}
        remaining, detail = agents.summarize_cursor(usage, plan)
        self.assertEqual(remaining, 100)
        self.assertEqual(detail, "100% remaining this week · 6d 23h")
        remaining, detail = agents.summarize_cursor(usage, {"planInfo": {"includedUsagePeriod": "INCLUDED_USAGE_PERIOD_5_HOUR"}})
        self.assertEqual(detail, "100% remaining in the 5h window · 6d 23h")
        remaining, detail = agents.summarize_cursor(usage)
        self.assertEqual(detail, "100% remaining this period · 6d 23h")

    def test_cursor_collector_uses_the_plan_window_and_renewal(self):
        reset = time.time() + 6 * 86400 + 23 * 3600 + 60
        renewal = reset + 24 * 86400
        usage = {"planUsage": {"totalPercentUsed": 0}, "billingCycleEnd": str(int(reset * 1000))}
        plan = {"planInfo": {"planName": "Premium", "price": "", "billingCycleEnd": str(int(renewal * 1000)),
                             "includedUsagePeriod": "INCLUDED_USAGE_PERIOD_WEEKLY", "includedUsageResetsAt": str(int(reset * 1000))}}
        requests = {agents.CURSOR_USAGE: usage, agents.CURSOR_PLAN: plan}
        with mock.patch.object(agents, "cursor_token", return_value="token"), \
                mock.patch.object(agents, "cursor_request", side_effect=lambda url, token: requests[url]):
            result = agents.collect_cursor()
        self.assertEqual(result["plan"], "Premium")
        # A Cursor plan of its own keeps the Cursor name.
        self.assertEqual(result["name"], "Cursor")
        self.assertNotIn("pool", result)
        self.assertEqual(result["windows"][0]["label"], "weekly")
        self.assertEqual(result["windows"][0]["reset_day"], time.strftime("%a %d %b %H:%M", time.localtime(int(reset))))
        self.assertAlmostEqual(result["windows"][0]["reset_at"], int(reset), delta=1)
        self.assertAlmostEqual(result["renewal"]["at"], int(renewal), delta=1)
        plan["planInfo"].pop("includedUsagePeriod")
        plan["planInfo"].pop("includedUsageResetsAt")
        with mock.patch.object(agents, "cursor_token", return_value="token"), \
                mock.patch.object(agents, "cursor_request", side_effect=lambda url, token: requests[url]):
            result = agents.collect_cursor()
        self.assertEqual(result["windows"][0]["label"], "period")
        self.assertEqual(result["windows"][0]["reset_day"], "")
        self.assertAlmostEqual(result["windows"][0]["reset_at"], int(reset), delta=1)

    def test_claude_plan_name_includes_tier(self):
        self.assertEqual(agents.claude_plan_name("pro", "default_claude_ai"), "Pro $20")
        self.assertEqual(agents.claude_plan_name("max", "default_claude_max_5x"), "Max 5x $100")
        self.assertEqual(agents.claude_plan_name("max", "default_claude_max_20x"), "Max 20x $200")
        self.assertEqual(agents.claude_plan_name("team", None), "Team")
        self.assertEqual(agents.claude_plan_name(None, None), "")

    def test_claude_profile_plan_reflects_upgrades(self):
        payload = {"account": {"email": "hidden"},
                   "organization": {"organization_type": "claude_max", "rate_limit_tier": "default_claude_max_5x"}}
        self.assertEqual(agents.claude_profile_plan(payload), "Max 5x $100")
        self.assertEqual(agents.claude_profile_plan({"organization": {"organization_type": "claude_pro"}}), "Pro $20")
        self.assertIsNone(agents.claude_profile_plan({"organization": None}))
        self.assertIsNone(agents.claude_profile_plan([]))

    def test_codex_renewal_prefers_cancellation_then_renewal(self):
        payload = {"entitlement": {"renews_at": "2026-10-25T20:38:01+00:00", "cancels_at": None}, "active_until": "2026-10-25T20:38:01Z"}
        renews = agents.iso_timestamp("2026-10-25T20:38:01Z")
        self.assertEqual(agents.codex_renewal(payload), {"at": renews, "ends": False})
        payload["entitlement"]["cancels_at"] = "2026-11-01T00:00:00+00:00"
        self.assertEqual(agents.codex_renewal(payload), {"at": agents.iso_timestamp("2026-11-01T00:00:00Z"), "ends": True})
        self.assertEqual(agents.codex_renewal({"entitlement": {}, "active_until": "2026-10-25T20:38:01Z"}), {"at": renews, "ends": False})
        self.assertIsNone(agents.codex_renewal({"entitlement": None}))
        self.assertIsNone(agents.codex_renewal([]))

    def test_cursor_renewal_is_the_billing_cycle_end(self):
        self.assertEqual(agents.cursor_renewal({"planInfo": {"billingCycleEnd": "1792330885000"}}), {"at": 1792330885.0, "ends": False})
        self.assertEqual(agents.cursor_renewal({"billingCycleEnd": 1792330885000}), {"at": 1792330885.0, "ends": False})
        self.assertIsNone(agents.cursor_renewal({"planInfo": {}}))
        self.assertIsNone(agents.cursor_renewal(None))

    def test_claude_configured_billing_day_replaces_the_estimate(self):
        now = time.mktime((2026, 10, 20, 12, 0, 0, 0, 0, -1))
        renewal = agents.claude_configured_renewal(18, now)
        self.assertEqual(renewal, {"at": time.mktime((2026, 11, 18, 0, 0, 0, 0, 0, -1)), "ends": False})
        self.assertNotIn("estimated", renewal)
        # Later this month, at local midnight.
        self.assertEqual(agents.claude_configured_renewal(25, now)["at"], time.mktime((2026, 10, 25, 0, 0, 0, 0, 0, -1)))
        # A day the next month lacks falls on its last day.
        self.assertEqual(agents.claude_configured_renewal(31, time.mktime((2026, 2, 1, 0, 0, 0, 0, 0, -1)))["at"],
                         time.mktime((2026, 2, 28, 0, 0, 0, 0, 0, -1)))
        self.assertEqual(agents.claude_configured_renewal(20, now)["at"], time.mktime((2026, 11, 20, 0, 0, 0, 0, 0, -1)))
        for bad in (None, 0, 32, "18", 18.0):
            self.assertIsNone(agents.claude_configured_renewal(bad, now))

    def test_claude_renewal_estimates_the_next_monthly_anniversary(self):
        payload = {"organization": {"subscription_status": "active", "subscription_created_at": "2026-01-31T08:48:49Z"}}
        now = agents.iso_timestamp("2026-10-08T10:00:00Z")
        estimate = agents.claude_renewal(payload, now)
        self.assertEqual(estimate["estimated"], True)
        self.assertEqual(estimate["ends"], False)
        # October has a 31st, so the anniversary falls on it; a shorter month would use its last day.
        self.assertEqual(agents.iso_timestamp("2026-10-31T08:48:49Z"), estimate["at"])
        february = agents.claude_renewal(payload, agents.iso_timestamp("2026-02-01T00:00:00Z"))
        self.assertEqual(agents.iso_timestamp("2026-02-28T08:48:49Z"), february["at"])
        self.assertIsNone(agents.claude_renewal({"organization": {"subscription_status": "canceled", "subscription_created_at": "2026-01-31T08:48:49Z"}}, now))
        self.assertIsNone(agents.claude_renewal({"organization": {"subscription_status": "active"}}, now))
        self.assertIsNone(agents.claude_renewal([], now))

    def test_codex_product_name(self):
        self.assertEqual(agents.codex_product_name({"entitlement": {"subscription_plan": "chatgptprolite"}}), "Pro $100")
        self.assertEqual(agents.codex_product_name({"entitlement": {"subscription_plan": "chatgptpro"}}), "Pro $200")
        self.assertIsNone(agents.codex_product_name({"entitlement": {"subscription_plan": "unknown"}}))
        self.assertIsNone(agents.codex_product_name({"entitlement": None}))
        self.assertIsNone(agents.codex_product_name([]))

    def agy_usage(self, groups):
        return {"conversation_id": "", "status": "SUCCESS", "response": "",
                "command": {"name": "usage", "data": {"description": "", "groups": groups}}}

    def test_google_ai_windows_fold_other_model_groups_into_the_gemini_rows(self):
        payload = self.agy_usage([
            {"name": "Gemini Models", "buckets": [
                {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.5849, "reset_time": "2030-01-06T11:10:07Z"},
                {"id": "gemini-5h", "window": "5h", "remaining_fraction": 1, "reset_time": "2030-01-01T20:37:30Z"}]},
            {"name": "Claude and GPT models", "buckets": [
                {"id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.08, "reset_time": "2030-01-06T11:10:07Z"},
                {"id": "3p-5h", "window": "5h", "remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z"}]}])
        windows = agents.summarize_google(payload)
        self.assertEqual([(item["label"], item["remaining_percent"]) for item in windows],
                         [("5h", 100), ("weekly", 58), ("5h Claude/GPT", 100), ("weekly Claude/GPT", 8)])
        # A window nothing has used yet has not started: agy gives it the epoch, which is no reset at all.
        self.assertIsNone(windows[2]["reset_at"])
        self.assertEqual(windows[2]["reset"], "")
        self.assertIsNotNone(windows[1]["reset_at"])

    def test_google_ai_card_keeps_two_rows(self):
        from fleetlight.app import group_windows
        payload = self.agy_usage([
            {"name": "Gemini Models", "buckets": [{"window": "weekly", "remaining_fraction": 0.6, "reset_time": "2030-01-06T11:10:07Z"},
                                                  {"window": "5h", "remaining_fraction": 0.9, "reset_time": "2030-01-01T20:37:30Z"}]},
            {"name": "Claude and GPT models", "buckets": [{"window": "weekly", "remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z"},
                                                          {"window": "5h", "remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z"}]}])
        rows = group_windows(agents.summarize_google(payload))
        self.assertEqual([(row["label"], [extra["name"] for extra in row.get("extras", [])]) for row in rows],
                         [("5h", ["Claude/GPT"]), ("weekly", ["Claude/GPT"])])

    def test_google_ai_reads_agy_without_leaving_a_log_and_reports_the_tightest_window(self):
        payload = self.agy_usage([{"name": "Gemini Models", "buckets": [
            {"window": "weekly", "remaining_fraction": 0.42, "reset_time": "2030-01-06T11:10:07Z"},
            {"window": "5h", "remaining_fraction": 0.97, "reset_time": "2030-01-01T20:37:30Z"}]}])
        completed = mock.Mock(stdout=json.dumps(payload), stderr="", returncode=0)
        # The tier is asked of agy itself; stubbed, so no test ever opens a session in a real agy.
        with mock.patch.object(agents, "which", return_value="/usr/bin/agy"), \
                mock.patch.object(agents, "agy_tier", return_value="Google AI Pro"), \
                mock.patch.dict(agents.google_profile, {"at": 0.0, "plan": None}), \
                mock.patch.object(agents.subprocess, "run", return_value=completed) as run:
            result = agents.collect_google()
        command = run.call_args.args[0]
        self.assertEqual(command[1:3], ["--log-file", agents.os.devnull])
        self.assertEqual(command[3:], ["usage", "--json"])
        self.assertEqual((result["name"], result["state"], result["remaining_percent"], result["plan"]),
                         ("Google AI", "ok", 42, "Google AI Pro"))

    def test_google_ai_without_agy_or_a_sign_in_says_what_to_do(self):
        with mock.patch.object(agents, "which", return_value=None):
            self.assertIn("Install the Antigravity CLI", agents.collect_google()["detail"])
        signed_out = mock.Mock(stdout="", stderr="Error: not signed in. Run agy to log in.", returncode=1)
        with mock.patch.object(agents, "which", return_value="/usr/bin/agy"), \
                mock.patch.object(agents, "agy_tier", return_value=None), \
                mock.patch.object(agents.subprocess, "run", return_value=signed_out):
            result = agents.collect_google()
        self.assertEqual((result["state"], result["name"]), ("unavailable", "Google AI"))
        self.assertIn("Sign in to the Antigravity CLI", result["detail"])

    def test_google_ai_is_checked_every_five_minutes_not_every_round(self):
        calls = []
        with mock.patch.dict(agents.COLLECTORS, {"google": lambda: calls.append(1) or {"id": "google", "state": "ok"}}), \
                mock.patch.dict(agents.google_schedule, {"next": 0.0}):
            agents.collect(["google"])
            agents.collect(["google"])
        self.assertEqual(len(calls), 1)

    def test_google_ai_renewal_comes_from_the_configured_billing_day(self):
        payload = self.agy_usage([{"name": "Gemini Models", "buckets": [
            {"window": "weekly", "remaining_fraction": 0.5, "reset_time": "2030-01-06T11:10:07Z"}]}])
        completed = mock.Mock(stdout=json.dumps(payload), stderr="", returncode=0)
        with mock.patch.object(agents, "which", return_value="/usr/bin/agy"), \
                mock.patch.object(agents, "agy_tier", return_value=None), \
                mock.patch.object(agents.subprocess, "run", return_value=completed):
            plain = agents.collect_google()
            dated = agents.collect_google(billing_day=18)
        # Google reports no renewal, so without a configured day the card shows none rather than a guess.
        self.assertNotIn("renewal", plain)
        renews = time.localtime(dated["renewal"]["at"])
        self.assertEqual((renews.tm_mday, renews.tm_hour, renews.tm_min), (18, 0, 0))
        self.assertGreater(dated["renewal"]["at"], time.time())
        self.assertFalse(dated["renewal"]["ends"])
        self.assertNotIn("estimated", dated["renewal"])

    def test_the_quota_round_hands_each_agent_its_own_billing_day(self):
        seen = {}
        def google(**kwargs):
            seen["google"] = kwargs
            return {"id": "google", "state": "ok"}
        def claude(**kwargs):
            seen["claude"] = kwargs
            return {"id": "claude", "state": "ok"}
        with mock.patch.dict(agents.COLLECTORS, {"google": google, "claude": claude}), \
                mock.patch.dict(agents.google_schedule, {"next": 0.0}), \
                mock.patch.dict(agents.claude_schedule, {"next": 0.0, "delay": agents.CLAUDE_INTERVAL}):
            agents.collect(["google", "claude"], claude_billing_day=9, google_billing_day=21)
        self.assertEqual(seen, {"google": {"billing_day": 21}, "claude": {"billing_day": 9}})

    FAKE_AGY = """#!/usr/bin/env python3
import json, os, sys
with open(os.environ["FAKE_AGY_LOG"], "a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")
if "acp" in sys.argv[1:]:
    for line in sys.stdin:
        message = json.loads(line)
        result = {}
        if message["method"] == "initialize":
            result = {"protocolVersion": 1, "_meta": {"antigravity": {"tier": True}}}
        elif message["method"] == "session/new":
            result = {"sessionId": os.environ["FAKE_AGY_SESSION"], "_meta": {"antigravity": {"tier": {"name": "Google AI Pro", "id": "g1-pro-tier"}}}}
        print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}), flush=True)
"""

    def run_fake_agy(self, session):
        import os, stat, tempfile
        with tempfile.TemporaryDirectory() as folder:
            agy, log = os.path.join(folder, "agy"), os.path.join(folder, "calls")
            with open(agy, "w") as handle:
                handle.write(self.FAKE_AGY)
            os.chmod(agy, stat.S_IRWXU)
            with mock.patch.dict(os.environ, {"FAKE_AGY_LOG": log, "FAKE_AGY_SESSION": session}):
                tier = agents.agy_tier(agy)
            with open(log) as handle:
                calls = [json.loads(line) for line in handle]
        return tier, calls

    def test_google_ai_tier_comes_from_agy_and_its_session_is_deleted_again(self):
        session = "453e470d-8b4d-45d6-a0a7-37f9b72a3d2b"
        tier, calls = self.run_fake_agy(session)
        self.assertEqual(tier, "Google AI Pro")
        self.assertEqual(calls, [["--log-file", agents.os.devnull, "acp"],
                                 ["--log-file", agents.os.devnull, "conversations", "clean", "--yes", session]])

    def test_only_a_well_formed_session_id_is_handed_to_agys_clean_command(self):
        tier, calls = self.run_fake_agy("--older-than=0d")
        self.assertEqual(tier, "Google AI Pro")
        self.assertEqual(calls, [["--log-file", agents.os.devnull, "acp"]])

    def test_google_ai_plan_is_asked_rarely_and_kept_when_agy_cannot_say(self):
        answers = iter(["Google AI Pro", None])
        with mock.patch.object(agents, "agy_tier", side_effect=lambda agy: next(answers)) as asked, \
                mock.patch.dict(agents.google_profile, {"at": 0.0, "plan": None}):
            self.assertEqual(agents.google_plan("/usr/bin/agy"), "Google AI Pro")
            self.assertEqual(agents.google_plan("/usr/bin/agy"), "Google AI Pro")
            self.assertEqual(asked.call_count, 1)
            agents.google_profile["at"] = 0.0
            self.assertEqual(agents.google_plan("/usr/bin/agy"), "Google AI Pro")
            self.assertEqual(asked.call_count, 2)

    def test_an_x_subscription_card_is_named_grok_for_the_pool_grok_and_cursor_share(self):
        reset = time.time() + 6 * 86400
        usage = {"planUsage": {"totalPercentUsed": 8}, "billingCycleEnd": str(int(reset * 1000))}
        plan = {"planInfo": {"planName": "Premium", "price": "", "includedUsagePeriod": "INCLUDED_USAGE_PERIOD_WEEKLY",
                             "includedUsageResetsAt": str(int(reset * 1000))}, "isMerged": True}
        requests = {agents.CURSOR_USAGE: usage, agents.CURSOR_PLAN: plan}
        with mock.patch.object(agents, "cursor_token", return_value="token"), \
                mock.patch.object(agents, "cursor_request", side_effect=lambda url, token: requests[url]):
            result = agents.collect_cursor()
        self.assertEqual((result["id"], result["name"], result["plan"]), ("cursor", "Grok", "X Subscription Premium"))
        self.assertIn("Grok and Cursor", result["pool"])
        self.assertEqual(result["remaining_percent"], 92)

