description: |-
  ICEKILL remediation for Security Hub control S3.8 (S3 Block Public Access
  should be enabled). Blocks all four public access settings on the given
  bucket. Written and deployed in Phase 1 but not invoked by anything;
  invocation from the orchestrator is a Phase 2 (contain/auto mode) change.
  See docs/plan-phase1.md and CLAUDE.md in the repo root.
schemaVersion: '0.3'
assumeRole: '{{ AutomationAssumeRole }}'
parameters:
  BucketName:
    type: String
    description: Name of the S3 bucket to remediate.
  AutomationAssumeRole:
    type: String
    description: >-
      ARN of the IAM role SSM Automation assumes to run this document.
      Defaults to the role Terraform provisions alongside this document.
    default: '${automation_role_arn}'
mainSteps:
  - name: getCurrentPublicAccessBlock
    action: aws:executeAwsApi
    description: >-
      Best-effort read of the bucket's current state before the fix, for
      evidence. Not fatal if the bucket has no Block Public Access
      configuration at all yet (that is, in fact, the S3.8 finding).
    onFailure: Continue
    isCritical: false
    inputs:
      Service: s3
      Api: GetPublicAccessBlock
      Bucket: '{{ BucketName }}'
    outputs:
      - Name: BeforeState
        Selector: $.PublicAccessBlockConfiguration
        Type: StringMap

  - name: blockPublicAccess
    action: aws:executeAwsApi
    description: The actual fix for S3.8.
    inputs:
      Service: s3
      Api: PutPublicAccessBlock
      Bucket: '{{ BucketName }}'
      PublicAccessBlockConfiguration:
        BlockPublicAcls: true
        IgnorePublicAcls: true
        BlockPublicPolicy: true
        RestrictPublicBuckets: true

  - name: getUpdatedPublicAccessBlock
    action: aws:executeAwsApi
    description: Confirms the fix took effect, for evidence.
    inputs:
      Service: s3
      Api: GetPublicAccessBlock
      Bucket: '{{ BucketName }}'
    outputs:
      - Name: AfterState
        Selector: $.PublicAccessBlockConfiguration
        Type: StringMap

outputs:
  - getCurrentPublicAccessBlock.BeforeState
  - getUpdatedPublicAccessBlock.AfterState
