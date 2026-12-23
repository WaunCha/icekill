description: |-
  ICEKILL remediation for Security Hub control EC2.2 (the VPC default
  security group should not allow inbound or outbound traffic). Reads the
  security group's current rules, then revokes every ingress and egress
  rule found. Fails if any rule is left afterwards. Started by the
  orchestrator in contain mode. See CLAUDE.md in the repo root.
schemaVersion: '0.3'
assumeRole: '{{ AutomationAssumeRole }}'
parameters:
  GroupId:
    type: String
    description: >-
      ID of the default security group to remediate (e.g. sg-0123456789).
      A Security Hub EC2.2 finding's Resources[0].Id is the group's ARN;
      the caller extracts the sg-... ID from it.
  AutomationAssumeRole:
    type: String
    description: >-
      ARN of the IAM role SSM Automation assumes to run this document.
      Defaults to the role Terraform provisions alongside this document.
    default: '${automation_role_arn}'
mainSteps:
  - name: describeDefaultSecurityGroup
    action: aws:executeAwsApi
    description: Reads the group's current rules so they can be revoked exactly.
    inputs:
      Service: ec2
      Api: DescribeSecurityGroups
      GroupIds:
        - '{{ GroupId }}'
    outputs:
      - Name: IpPermissions
        Selector: $.SecurityGroups[0].IpPermissions
        Type: MapList
      - Name: IpPermissionsEgress
        Selector: $.SecurityGroups[0].IpPermissionsEgress
        Type: MapList

  - name: revokeIngressRules
    action: aws:executeAwsApi
    description: >-
      Revokes every ingress rule found. onFailure: Continue because the
      EC2 API rejects a Revoke call with an empty rule list, which
      happens if the group already has no ingress rules (already at the
      EC2.2-compliant state), not an actual error.
    onFailure: Continue
    inputs:
      Service: ec2
      Api: RevokeSecurityGroupIngress
      GroupId: '{{ GroupId }}'
      IpPermissions: '{{ describeDefaultSecurityGroup.IpPermissions }}'

  - name: revokeEgressRules
    action: aws:executeAwsApi
    description: Revokes every egress rule found. Same empty-list caveat as ingress.
    onFailure: Continue
    inputs:
      Service: ec2
      Api: RevokeSecurityGroupEgress
      GroupId: '{{ GroupId }}'
      IpPermissions: '{{ describeDefaultSecurityGroup.IpPermissionsEgress }}'

  - name: describeUpdatedSecurityGroup
    action: aws:executeAwsApi
    description: Reads the group's rules after the fix, for evidence.
    inputs:
      Service: ec2
      Api: DescribeSecurityGroups
      GroupIds:
        - '{{ GroupId }}'
    outputs:
      - Name: IpPermissions
        Selector: $.SecurityGroups[0].IpPermissions
        Type: MapList
      - Name: IpPermissionsEgress
        Selector: $.SecurityGroups[0].IpPermissionsEgress
        Type: MapList

  - name: verifyNoRulesRemain
    action: aws:executeScript
    description: >-
      Fails the execution if any rule is left. Needed because the revoke
      steps continue on every error, not only the empty-list one.
    inputs:
      Runtime: python3.12
      Handler: verify_no_rules
      InputPayload:
        GroupId: '{{ GroupId }}'
      Script: |-
        ${indent(8, verify_script)}

outputs:
  - describeDefaultSecurityGroup.IpPermissions
  - describeDefaultSecurityGroup.IpPermissionsEgress
  - describeUpdatedSecurityGroup.IpPermissions
  - describeUpdatedSecurityGroup.IpPermissionsEgress
