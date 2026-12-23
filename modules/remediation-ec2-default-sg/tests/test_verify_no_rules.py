"""Unit tests for scripts/verify_no_rules.py. No real AWS calls.

Run from the repo root:
    python -m unittest discover -s modules/remediation-ec2-default-sg/tests -v
"""

import os
import sys
import unittest
from unittest.mock import MagicMock, patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "scripts"))

import verify_no_rules as script  # noqa: E402

RULE = {"IpProtocol": "-1"}


def _group(ingress=(), egress=()):
    return {"SecurityGroups": [{"IpPermissions": list(ingress), "IpPermissionsEgress": list(egress)}]}


class VerifyNoRulesTests(unittest.TestCase):
    def setUp(self):
        self.ec2 = MagicMock()
        for patcher in (
            patch.object(script.boto3, "client", return_value=self.ec2),
            patch.object(script.time, "sleep"),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    def _run(self):
        return script.verify_no_rules({"GroupId": "sg-1"}, None)

    def test_empty_group_passes(self):
        self.ec2.describe_security_groups.return_value = _group()
        self.assertTrue(self._run()["Compliant"])

    def test_remaining_ingress_fails(self):
        self.ec2.describe_security_groups.return_value = _group(ingress=[RULE])
        with self.assertRaises(RuntimeError):
            self._run()

    def test_remaining_egress_fails(self):
        self.ec2.describe_security_groups.return_value = _group(egress=[RULE])
        with self.assertRaises(RuntimeError):
            self._run()

    def test_stale_first_read_is_retried(self):
        self.ec2.describe_security_groups.side_effect = [_group(egress=[RULE]), _group()]
        self.assertTrue(self._run()["Compliant"])


if __name__ == "__main__":
    unittest.main()
