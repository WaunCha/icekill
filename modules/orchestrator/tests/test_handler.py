"""Unit tests for modules/orchestrator/src/handler.py.

Pure unittest + unittest.mock, no third-party test dependencies, matching
the boto3-plus-stdlib-only constraint the handler itself follows. No real
AWS calls are made: the module-level `securityhub` and `ssm` clients are
patched out.

Run from the repo root:
    python -m unittest modules.orchestrator.tests.test_handler -v
"""

from __future__ import annotations

import json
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


def _finding(control_id: str, finding_id: str = "finding-1", resource_arn: str | None = None) -> dict:
    if resource_arn is None:
        if control_id == "EC2.2":
            resource_arn = f"arn:aws:ec2:us-east-1:123456789012:security-group/sg-{finding_id}"
        else:
            resource_arn = f"arn:aws:s3:::example-bucket-{finding_id}"

    return {
        "Id": finding_id,
        "ProductArn": "arn:aws:securityhub:us-east-1::product/aws/securityhub",
        "Compliance": {"SecurityControlId": control_id, "Status": "FAILED"},
        "Resources": [{"Id": resource_arn}],
        "RecordState": "ACTIVE",
        "Workflow": {"Status": "NEW"},
    }


def _event(*findings: dict) -> dict:
    return {"detail": {"findings": list(findings)}}


class LambdaHandlerModeDispatchTests(unittest.TestCase):
    """One test per remediation_mode branch, per docs/plan-phase2.md."""

    def setUp(self) -> None:
        self.securityhub_patcher = patch.object(handler, "securityhub", MagicMock())
        self.mock_securityhub = self.securityhub_patcher.start()
        self.addCleanup(self.securityhub_patcher.stop)

        self.ssm_patcher = patch.object(handler, "ssm", MagicMock())
        self.mock_ssm = self.ssm_patcher.start()
        self.addCleanup(self.ssm_patcher.stop)

    def test_detect_mode_logs_action_never_mutates(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            result = handler.lambda_handler(_event(_finding("S3.8")), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "detect"})
        self.mock_securityhub.batch_update_findings.assert_called_once()
        self.mock_ssm.start_automation_execution.assert_not_called()

    def test_auto_mode_is_not_implemented_but_still_no_mutation(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "auto"}):
            result = handler.lambda_handler(_event(_finding("S3.8")), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "auto"})
        self.mock_ssm.start_automation_execution.assert_not_called()
        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(kwargs["Workflow"], {"Status": "NOTIFIED"})

    def test_default_mode_is_detect_when_env_var_unset(self) -> None:
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("REMEDIATION_MODE", None)
            result = handler.lambda_handler(_event(_finding("S3.8")), context=None)

        self.assertEqual(result["mode"], "detect")


class ContainModeTests(unittest.TestCase):
    """contain mode: real SSM invocation, per docs/plan-phase2.md §2-3."""

    def setUp(self) -> None:
        self.securityhub_patcher = patch.object(handler, "securityhub", MagicMock())
        self.mock_securityhub = self.securityhub_patcher.start()
        self.addCleanup(self.securityhub_patcher.stop)

        self.ssm_patcher = patch.object(handler, "ssm", MagicMock())
        self.mock_ssm = self.ssm_patcher.start()
        self.addCleanup(self.ssm_patcher.stop)
        self.mock_ssm.start_automation_execution.return_value = {"AutomationExecutionId": "exec-123"}

    @staticmethod
    def _env(automation_documents: dict[str, str]) -> dict[str, str]:
        return {
            "REMEDIATION_MODE": "contain",
            "AUTOMATION_DOCUMENTS": json.dumps(automation_documents),
        }

    def test_success_invokes_ssm_with_s3_parameters_and_marks_resolved(self) -> None:
        finding = _finding("S3.8", finding_id="f1", resource_arn="arn:aws:s3:::my-bucket")
        with patch.dict(os.environ, self._env({"S3.8": "killice-dev-remediate-s3-8"})):
            result = handler.lambda_handler(_event(finding), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "contain"})
        self.mock_ssm.start_automation_execution.assert_called_once_with(
            DocumentName="killice-dev-remediate-s3-8",
            Parameters={"BucketName": ["my-bucket"]},
        )
        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(kwargs["Workflow"], {"Status": "RESOLVED"})

    def test_success_invokes_ssm_with_ec2_parameters(self) -> None:
        finding = _finding(
            "EC2.2",
            finding_id="f2",
            resource_arn="arn:aws:ec2:us-east-1:123456789012:security-group/sg-0abc123",
        )
        with patch.dict(os.environ, self._env({"EC2.2": "killice-dev-remediate-ec2-2"})):
            handler.lambda_handler(_event(finding), context=None)

        self.mock_ssm.start_automation_execution.assert_called_once_with(
            DocumentName="killice-dev-remediate-ec2-2",
            Parameters={"GroupId": ["sg-0abc123"]},
        )

    def test_no_document_mapped_leaves_finding_new(self) -> None:
        finding = _finding("S3.8", finding_id="f3")
        with patch.dict(os.environ, self._env({})):  # no mapping for S3.8
            result = handler.lambda_handler(_event(finding), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "contain"})
        self.mock_ssm.start_automation_execution.assert_not_called()
        self.mock_securityhub.batch_update_findings.assert_not_called()

    def test_ssm_failure_leaves_finding_new(self) -> None:
        self.mock_ssm.start_automation_execution.side_effect = RuntimeError("boom")
        finding = _finding("S3.8", finding_id="f4")
        with patch.dict(os.environ, self._env({"S3.8": "killice-dev-remediate-s3-8"})):
            result = handler.lambda_handler(_event(finding), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "contain"})
        self.mock_securityhub.batch_update_findings.assert_not_called()

    def test_mixed_success_and_failure_only_updates_the_successful_one(self) -> None:
        ok_finding = _finding("S3.8", finding_id="ok", resource_arn="arn:aws:s3:::ok-bucket")
        unmapped_finding = _finding("EC2.2", finding_id="unmapped")  # no doc mapped for EC2.2

        with patch.dict(os.environ, self._env({"S3.8": "killice-dev-remediate-s3-8"})):
            result = handler.lambda_handler(_event(ok_finding, unmapped_finding), context=None)

        self.assertEqual(result["processed"], 2)
        self.mock_securityhub.batch_update_findings.assert_called_once()
        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(
            kwargs["FindingIdentifiers"],
            [{"Id": "ok", "ProductArn": ok_finding["ProductArn"]}],
        )


class WorkflowStatusTests(unittest.TestCase):
    """Asserts each mode sets the workflow status CLAUDE.md documents for it."""

    def setUp(self) -> None:
        self.securityhub_patcher = patch.object(handler, "securityhub", MagicMock())
        self.mock_securityhub = self.securityhub_patcher.start()
        self.addCleanup(self.securityhub_patcher.stop)

        self.ssm_patcher = patch.object(handler, "ssm", MagicMock())
        self.mock_ssm = self.ssm_patcher.start()
        self.addCleanup(self.ssm_patcher.stop)
        self.mock_ssm.start_automation_execution.return_value = {"AutomationExecutionId": "exec-1"}

    def test_detect_mode_sets_notified(self) -> None:
        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            handler.lambda_handler(_event(_finding("S3.8")), context=None)

        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(kwargs["Workflow"], {"Status": "NOTIFIED"})

    def test_contain_mode_success_sets_resolved_not_notified(self) -> None:
        env = {
            "REMEDIATION_MODE": "contain",
            "AUTOMATION_DOCUMENTS": json.dumps({"S3.8": "killice-dev-remediate-s3-8"}),
        }
        with patch.dict(os.environ, env):
            handler.lambda_handler(_event(_finding("S3.8")), context=None)

        _, kwargs = self.mock_securityhub.batch_update_findings.call_args
        self.assertEqual(kwargs["Workflow"], {"Status": "RESOLVED"})
        self.assertNotEqual(kwargs["Workflow"]["Status"], "NOTIFIED")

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

        self.ssm_patcher = patch.object(handler, "ssm", MagicMock())
        self.mock_ssm = self.ssm_patcher.start()
        self.addCleanup(self.ssm_patcher.stop)

    def test_finding_missing_required_field_is_skipped_not_fatal(self) -> None:
        broken = {"Id": "broken-finding"}  # missing Compliance, Resources, ProductArn
        good = _finding("S3.8", finding_id="good-finding")

        with patch.dict(os.environ, {"REMEDIATION_MODE": "detect"}):
            result = handler.lambda_handler(_event(broken, good), context=None)

        self.assertEqual(result, {"processed": 1, "mode": "detect"})
        self.mock_securityhub.batch_update_findings.assert_called_once()


if __name__ == "__main__":
    unittest.main()
