terraform {
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # Local backend, deliberately: this is a portfolio example, not a
  # production deployment target, and a reader shouldn't need to
  # provision an S3 state bucket just to try it. Before using this as a
  # real deployment, switch to a remote backend, e.g.:
  #
  # backend "s3" {
  #   bucket       = "your-terraform-state-bucket"
  #   key          = "icekill/single-account/terraform.tfstate"
  #   region       = "us-east-1"
  #   encrypt      = true
  #   use_lockfile = true
  # }
}
