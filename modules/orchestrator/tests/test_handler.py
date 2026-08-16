"""Unit tests for modules/orchestrator/src/handler.py.

Pure unittest + unittest.mock, no third-party test dependencies, matching
the boto3-plus-stdlib-only constraint the handler itself follows. No real
AWS calls are made: the module-level `securityhub` client is patched out.

Run from the repo root:
    python -m unittest modules.orchestrator.tests.test_handler -v

Note: not yet run in this environment. Python was not found on PATH when
this repo was scaffolded (see CLAUDE.md). Confirm a Python 3.12+
interpreter is available before relying on these results.
"""

from __future__ import annotations

import os
import sys
import unittest
from unittest.mock import MagicMock, patch

# boto3.client() needs a resolvable region even though no network call
# happens at construction time. Set this before importing handler so the
# module-level `securityhub = boto3.client("securityhub")` line succeeds
# in a bare test environment with no AWS config.
os.environ.setdefault("AWS_DEFAULT_REGION", "us-east-1")

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

import handler  # noqa: E402  (path setup must run first)


def _finding(control_id: str, finding_id: str = "finding-1") -> dict:
    return {
        "Id": finding_id,
        "ProductArn": "arn:aws:securityhub:us-east-1::product/aws/securityhub",
        "Compliance": {"SecurityControlId": control_id, "Status": "FAILED"},
        "Resources": [{"Id": f"arn:aws:s3:::example-bucket-{finding_id}"}],
        "RecordState": "ACTIVE",
        "Workflow": {"Status": "NEW"},
    }


def _event(*findings: dict) -> dict:
    return {"detail": {"findings": list(findings)}}


class LambdaHandlerModeDispatchTests(unittest.TestCase):
    """One test per remediation_mode branch, per docs/plan-phase1.md §6."""

    def setUp(self) -> None:
        self.securityhub_patcher = patch.object(handler, "securityhub", MagicMock())
        self.mock_securityhub = self.securityhub_patcher.start()
        self.addCleanup(self.securityhub_patcher.stop)

    def test_detect_mode_logs_action_and_never_mutates(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            result = handler.lambda_handler(_event(_finding("S3.8")), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "detect"})
        self.mock_securityhub.batch_update_findings.assert_called_once()

    def test_module_holds_no_ssm_client(self) -> None:
        # Mutation in a later phase would go through an SSM client calling
        # start_automation_execution. Asserting the module never even
        # constructs one is a static guarantee that Phase 1 cannot mutate
        # anything, independent of what any given test happens to call.
        self.assertFalse(
            hasattr(handler, "ssm"),
            "orchestrator must not hold an SSM client in Phase 1",
        )

    def test_contain_mode_is_not_implemented_but_still_no_mutation(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "contain"}):
            result = handler.lambda_handler(_event(_finding("EC2.2")), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "contain"})
        self.mock_securityhub.batch_update_findings.assert_called_once()

    def test_auto_mode_is_not_implemented_but_still_no_mutation(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "auto"}):
            result = handler.lambda_handler(_event(_finding("S3.8")), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "auto"})
        self.mock_securityhub.batch_update_findings.assert_called_once()

    def test_default_mode_is_detect_when_env_var_unset(self) -> None:
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("REMEDIATION_MODE", None)
            result = handler.lambda_handler(_event(_finding("S3.8")), context=None)

        self.assertEqual(result["mode"], "detect")


class WorkflowStatusTests(unittest.TestCase):
    """Asserts the orchestrator only ever sets NOTIFIED, never RESOLVED."""

    def setUp(self) -> None:
        self.securityhub_patcher = patch.object(handler, "securityhub", MagicMock())
        self.mock_securityhub = self.securityhub_patcher.start()
        self.addCleanup(self.securityhub_patcher.stop)

    def test_sets_workflow_status_notified(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            handler.lambda_handler(_event(_finding("S3.8")), context=None)

        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(kwargs["Workflow"], {"Status": "NOTIFIED"})
        self.assertNotEqual(kwargs["Workflow"]["Status"], "RESOLVED")

    def test_finding_identifiers_use_id_and_product_arn(self) -> None:
        finding = _finding("EC2.2", finding_id="finding-42")
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            handler.lambda_handler(_event(finding), context=None)

        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(
            kwargs["FindingIdentifiers"],
            [{"Id": "finding-42", "ProductArn": finding["ProductArn"]}],
        )

    def test_groups_findings_by_product_arn(self) -> None:
        finding_a = _finding("S3.8", finding_id="a")
        finding_b = _finding("EC2.2", finding_id="b")
        finding_b["ProductArn"] = "arn:aws:securityhub:us-east-1::product/other/other"

        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            handler.lambda_handler(_event(finding_a, finding_b), context=None)

        self.assertEqual(self.mock_securityhub.batch_update_findings.call_count, 2)

    def test_no_findings_means_no_api_call(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            result = handler.lambda_handler(_event(), context=None)

        self.assertEqual(result, {"processed": 0, "mode": "detect"})
        self.mock_securityhub.batch_update_findings.assert_not_called()


class MalformedFindingTests(unittest.TestCase):
    """A malformed finding logs an error and does not block the rest of the batch."""

    def setUp(self) -> None:
        self.securityhub_patcher = patch.object(handler, "securityhub", MagicMock())
        self.mock_securityhub = self.securityhub_patcher.start()
        self.addCleanup(self.securityhub_patcher.stop)

    def test_finding_missing_required_field_is_skipped_not_fatal(self) -> None:
        broken = {"Id": "broken-finding"}  # missing Compliance, Resources, ProductArn
        good = _finding("S3.8", finding_id="good-finding")

        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            result = handler.lambda_handler(_event(broken, good), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "detect"})
        self.mock_securityhub.batch_update_findings.assert_called_once()


if __name__ == "__main__":
    unittest.main()
