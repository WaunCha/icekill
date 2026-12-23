terraform {
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # Local backend, deliberately: this is a portfolio example, not a
  # production deployment target. Before using this for a real member
  # account, switch to a remote backend, e.g.:
  #
  # backend "s3" {
  #   bucket       = "your-terraform-state-bucket"
  #   key          = "icekill/multi-account/spoke/terraform.tfstate"
  #   region       = "us-east-1"
  #   encrypt      = true
  #   use_lockfile = true
  # }
}
