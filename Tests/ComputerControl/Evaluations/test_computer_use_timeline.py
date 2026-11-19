"""Metadata correlation only: no application, browser or logged actions execute."""

import importlib.util
import json
from pathlib import Path
import unittest
import uuid

spec = importlib.util.spec_from_file_location(
    "computer_use_timeline",
    Path(__file__).resolve().parents[3] / "scripts/computer-use-timeline.py",
)
timeline = importlib.util.module_from_spec(spec)
spec.loader.exec_module(timeline)


class ComputerUseTimelineTests(unittest.TestCase):
    def setUp(self):
        self.interaction, self.tool, self.other, self.span, self.launch = [
            str(uuid.uuid4()) for _ in range(5)
        ]

    def app(self):
        return {
            "hasMore": False,
            "warnings": [],
            "records": [
                {
                    "context": {
                        "launchID": self.launch,
                        "interactionID": self.interaction.upper(),
                        "toolCallID": self.tool.upper(),
                        "spanID": self.span,
                    },
                    "event": "computerUseToolStarted",
                },
                {
                    "context": {"interactionID": self.other, "toolCallID": self.tool},
                    "event": "foreign",
                },
                {
                    "context": {
                        "launchID": self.launch,
                        "interactionID": self.interaction,
                    },
                    "event": "firstToolActivity",
                },
            ],
        }

    def status(self):
        return {
            "records": [
                {
                    "status": {
                        "launchID": self.launch,
                        "stale": False,
                        "writerStale": False,
                        "health": {
                            "droppedRecords": 0,
                            "encodingFailures": 0,
                            "writeFailures": 0,
                            "rotationFailures": 0,
                        },
                    }
                }
            ]
        }

    def backend(self):
        return {
            "selectionIncomplete": False,
            "records": [
                {
                    "interactionID": self.interaction,
                    "toolCallID": self.tool,
                    "event": "span_end",
                    "phase": "cdp_readiness",
                    "elapsedMs": 17,
                    "late": True,
                },
                {
                    "interactionID": self.other,
                    "toolCallID": self.tool,
                    "event": "foreign",
                },
            ],
        }

    def testJoinsCaseInsensitiveLocalUUIDsAndKeepsPhaseEvidence(self):
        app = self.app()
        app["records"] = [
            row
            for row in app["records"]
            if row.get("context", {}).get("interactionID", "").lower()
            == self.interaction
        ]
        report = timeline.join_reports(
            self.interaction, app, self.backend(), app_status=self.status()
        )
        self.assertFalse(report["incomplete"])
        self.assertEqual(len(report["tools"]), 1)
        call = report["tools"][0]
        self.assertEqual(call["toolCallID"], self.tool)
        self.assertEqual(
            call["coverage"], {"appObserved": True, "backendObserved": True}
        )
        self.assertEqual(call["backendEvents"][0]["elapsedMs"], 17)
        self.assertTrue(call["backendEvents"][0]["late"])
        self.assertNotIn("foreign", json.dumps(report))

    def testEvaluationViewKeepsFullAllowlistedEventsWithoutByteLimitLoss(self):
        app, backend = self.app(), self.backend()
        app_event = dict(app["records"][0])
        app_event["details"] = {"durationMS": 9, "privateText": "NEVER LEAK" * 160}
        app["records"] = [app_event] * 140
        backend_event = dict(backend["records"][0])
        backend_event["unneededMetadata"] = "NEVER LEAK" * 160
        backend["records"] = [backend_event] * 140
        original = timeline.join_reports(
            self.interaction, app, backend, app_status=self.status())
        compact = timeline.join_reports(
            self.interaction, app, backend, app_status=self.status(),
            evaluation_view=True)
        self.assertGreater(original["outputOmittedEvents"], 0)
        self.assertFalse(compact["incomplete"])
        self.assertEqual(compact["outputOmittedEvents"], 0)
        self.assertEqual(compact["evaluationProjection"], "allowlisted_events_v1")
        self.assertNotIn("chronology", compact)
        self.assertEqual(len(compact["tools"][0]["appEvents"]), 140)
        self.assertEqual(len(compact["tools"][0]["backendEvents"]), 140)
        self.assertEqual(compact["tools"][0]["appEvents"][0]["details"],
                         {"durationMS": 9})
        self.assertNotIn("NEVER LEAK", json.dumps(compact))
        self.assertLessEqual(len(json.dumps(compact, separators=(",", ":")).encode()),
                             65536)

        # Compression is not a health waiver: source-reader gaps still fail
        # coverage despite having a complete compact result under the cap.
        backend["selectionIncomplete"] = True
        incomplete = timeline.join_reports(
            self.interaction, app, backend, app_status=self.status(),
            evaluation_view=True)
        self.assertTrue(incomplete["incomplete"])
        self.assertIn("backend_capture_or_selection_incomplete",
                      incomplete["incompleteReasons"])

    def testEvaluationProjectionKeepsOnlySafeFailureOrigin(self):
        backend = self.backend()
        backend["records"][0].update({
            "event": "execution_end", "outcome": "failed",
            "failureOrigin": {"kind": "js_rejection", "stage": "settle"},
            "error": "PRIVATE_EXCEPTION", "rawCode": "PRIVATE_SOURCE",
        })
        report = timeline.join_reports(
            self.interaction, self.app(), backend,
            app_status=self.status(), evaluation_view=True)
        record = report["tools"][0]["backendEvents"][0]
        self.assertEqual(record["failureOrigin"], {
            "kind": "js_rejection", "stage": "settle"})
        self.assertNotIn("PRIVATE", json.dumps(report))
        backend["records"][0]["failureOrigin"] = {
            "kind": "PRIVATE_SOURCE", "stage": "settle"}
        poisoned = timeline.join_reports(
            self.interaction, self.app(), backend,
            app_status=self.status(), evaluation_view=True)
        self.assertNotIn("failureOrigin", poisoned["tools"][0]["backendEvents"][0])

    def testBoundedReaderToTimelineCarriesFailureOriginWithoutPrivateData(self):
        module = importlib.util.spec_from_file_location(
            "cua_reader_for_projection",
            Path(__file__).resolve().parents[3] / "ComputerUse/scripts/diagnostics.py")
        reader = importlib.util.module_from_spec(module)
        module.loader.exec_module(reader)
        run_id = str(uuid.uuid4())
        original = self.backend()["records"][0]
        original.update({
            "runId": run_id, "sequence": 1,
            "timestamp": "2026-11-05T10:00:00.000Z",
            "event": "execution_end", "outcome": "failed",
            "failureOrigin": {"kind": "native_refusal", "stage": "native"},
            "error": "PRIVATE_NATIVE_FAILURE",
        })
        cleaned = reader.clean(original, run_id)
        backend = {"records": [cleaned], "selectionIncomplete": False}
        report = timeline.join_reports(
            self.interaction, self.app(), backend,
            app_status=self.status(), evaluation_view=True)
        self.assertEqual(report["tools"][0]["backendEvents"][0]["failureOrigin"], {
            "kind": "native_refusal", "stage": "native"})
        self.assertNotIn("PRIVATE", json.dumps(report))

    def testUnavailableAndTruncatedEvidenceRemainExplicit(self):
        app = self.app()
        app.update(
            hasMore=True,
            nextCursor="opaque-page-cursor",
            warnings=[{"code": "dropped"}],
        )
        backend = self.backend()
        backend.update(selectionIncomplete=True, omittedRecords=7)
        report = timeline.join_reports(self.interaction, app, backend)
        self.assertTrue(report["incomplete"])
        self.assertIn("app_page_remaining", report["incompleteReasons"])
        self.assertIn(
            "backend_capture_or_selection_incomplete", report["incompleteReasons"]
        )
        self.assertEqual(report["backendPage"]["omittedRecords"], 7)
        report = timeline.join_reports(
            self.interaction, self.app(), {"unavailable": "reader_unavailable"}
        )
        self.assertIn("backend_reader_unavailable", report["incompleteReasons"])
        self.assertFalse(report["tools"][0]["coverage"]["backendObserved"])

    def testSingleToolFilterAndBoundedOutput(self):
        app = self.app()
        app["records"].append(
            {
                "context": {
                    "interactionID": self.interaction,
                    "toolCallID": self.other,
                },
                "event": "computerUseToolStarted",
            }
        )
        backend = self.backend()
        backend["records"] = backend["records"][:1] * 100
        report = timeline.join_reports(
            self.interaction, app, backend, tool=self.tool, max_bytes=4096
        )
        self.assertEqual(len(report["tools"]), 1)
        self.assertTrue(report["incomplete"])
        self.assertGreater(report["outputOmittedEvents"], 0)
        self.assertLessEqual(
            len(json.dumps(report, separators=(",", ":")).encode()), 4096
        )
        self.assertEqual(report["interactionEvents"], [])

    def testVoiceOnlyInteractionDoesNotRequireComputerUseOrBackendReader(self):
        app = {
            "records": [
                {
                    "context": {
                        "launchID": self.launch,
                        "interactionID": self.interaction,
                    },
                    "event": "transcriptionCompleted",
                    "timestamp": "2026-11-02T11:00:00Z",
                }
            ]
        }
        report = timeline.join_reports(
            self.interaction,
            app,
            {"unavailable": "reader_unavailable"},
            app_status=self.status(),
        )
        self.assertFalse(report["computerUseExpected"])
        self.assertFalse(report["incomplete"])
        self.assertEqual(report["chronology"]["events"][0]["source"], "companion")
        self.assertEqual(report["analysis"]["taskOutcome"], "not_evaluated")

    def testNonNativeAgentToolIsPartOfTimelineNotAnUnpairedCUA(self):
        app = {
            "records": [
                {
                    "context": {
                        "launchID": self.launch,
                        "interactionID": self.interaction,
                        "toolCallID": self.tool,
                    },
                    "event": "toolCallCompleted",
                    "timestamp": "2026-11-02T11:00:00Z",
                }
            ]
        }
        report = timeline.join_reports(
            self.interaction, app, {"records": []}, app_status=self.status()
        )
        self.assertFalse(report["computerUseExpected"])
        self.assertEqual(report["tools"], [])
        self.assertEqual(report["interactionEvents"][0]["event"], "toolCallCompleted")

    def testAbsentOrInvalidCorrelationDoesNotInventLinkage(self):
        report = timeline.join_reports(
            self.interaction, {"records": []}, {"records": [{"toolCallID": self.tool}]}
        )
        self.assertTrue(report["incomplete"])
        self.assertEqual(report["tools"], [])
        with self.assertRaises(ValueError):
            timeline.join_reports("not-a-uuid", self.app(), self.backend())

    def testRuntimeProfileIsExplicitlyInspectionTimeNotHistoricalProof(self):
        import tempfile
        from pathlib import Path

        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "connection.json"
            path.write_text(
                json.dumps(
                    {
                        "release": "a" * 20,
                        "provider": "upstream",
                        "files": {"dist/server.js": "hash"},
                    }
                )
            )
            path.chmod(0o600)
            snapshot = timeline.runtime_profile_snapshot(path)
            self.assertTrue(snapshot["available"])
            self.assertEqual(
                snapshot["provenance"], "current_profile_only_not_per_interaction"
            )
            self.assertFalse(snapshot["browserConfigured"])
            report = timeline.join_reports(
                self.interaction,
                self.app(),
                self.backend(),
                app_status=self.status(),
                runtime_profile=snapshot,
            )
            self.assertEqual(report["runtimeProfileAtInspection"]["release"], "a" * 20)
            path.chmod(0o644)
            self.assertFalse(timeline.runtime_profile_snapshot(path)["available"])
            path.unlink()
            self.assertFalse(timeline.runtime_profile_snapshot(path)["available"])

    def testDroppedRecordsAndWrongLaunchCannotAppearComplete(self):
        status = self.status()
        status["records"][0]["status"]["health"]["droppedRecords"] = 3
        report = timeline.join_reports(
            self.interaction, self.app(), self.backend(), app_status=status
        )
        self.assertTrue(report["incomplete"])
        self.assertIn("app_capture_loss", report["incompleteReasons"])
        status["records"][0]["status"]["launchID"] = self.other
        report = timeline.join_reports(
            self.interaction, self.app(), self.backend(), app_status=status
        )
        self.assertIn("app_health_launch_unverified", report["incompleteReasons"])
        report = timeline.join_reports(self.interaction, self.app(), self.backend())
        self.assertIn("app_capture_health_unavailable", report["incompleteReasons"])
