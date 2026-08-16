# examples/single-account

**Status:** planned, not yet implemented (see [docs/plan-phase1.md](../../docs/plan-phase1.md)).

The Phase 1 composition: wires `modules/detection`, `modules/orchestrator`,
`modules/remediation-s3-public-access`, and `modules/remediation-ec2-default-sg`
together into a single deployable stack for one AWS account. This is both
the reference deployment and the example a reader would `terraform init`
to try KILLICE.

Uses local state by default (this is a portfolio example, not a production
deployment target). See the module docs and `docs/plan-phase1.md` for the
remote-backend guidance to use instead in a real account.
