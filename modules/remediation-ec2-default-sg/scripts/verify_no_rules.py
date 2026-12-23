"""Final step of the EC2.2 Automation document.

Embedded into the document by templatefile() (see main.tf) and run by
aws:executeScript. The revoke steps use onFailure: Continue, which SSM
does not count as a failed execution, so without this check a denied
revoke would still end in "Success". Raising here fails the execution.

Do not use double curly braces in this file: SSM treats them as its own
variable syntax.
"""

import time

import boto3

ATTEMPTS = 5
DELAY_SECONDS = 3


def verify_no_rules(events, context):
    group_id = events["GroupId"]
    ec2 = boto3.client("ec2")

    # EC2 reads are eventually consistent, so a rule revoked a moment ago
    # can still show up briefly.
    for attempt in range(ATTEMPTS):
        group = ec2.describe_security_groups(GroupIds=[group_id])["SecurityGroups"][0]
        ingress = len(group["IpPermissions"])
        egress = len(group["IpPermissionsEgress"])
        if ingress == 0 and egress == 0:
            return dict(GroupId=group_id, Compliant=True)
        if attempt < ATTEMPTS - 1:
            time.sleep(DELAY_SECONDS)

    raise RuntimeError(
        f"{group_id} still has {ingress} ingress and {egress} egress rule sets after remediation"
    )
