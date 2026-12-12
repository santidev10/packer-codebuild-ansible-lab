packer {
  required_plugins {
    amazon = {
      version = ">= 1.3.0"
      source  = "github.com/hashicorp/amazon"
    }
    # The `ansible` provisioner lives in its own plugin
    ansible = {
      version = ">= 1.1.0"
      source  = "github.com/hashicorp/ansible"
    }
  }
}

# Set from CodeBuild env vars PKR_VAR_<name>
variable "region" {
  type    = string
  default = "us-east-1"
}
variable "instance_type" {
  type    = string
  default = "t3.medium"
}
variable "instance_profile" {
  type        = string
  description = "Instance profile attached to the TEMP instance"
}
variable "drop_bucket" {
  type        = string
  description = "S3 bucket holding the offline drop zip"
}
variable "subnet_id" {
  type        = string
  description = "Public subnet in the lab VPC (from the CloudFormation stack)"
}
variable "drop_key" {
  type    = string
  default = "drops/site-1.0.zip"
}

locals {
  timestamp = regex_replace(timestamp(), "[- TZ:]", "")
}

# The source block describes the TEMPORARY Windows EC2 instance Packer launches.
source "amazon-ebs" "lab" {
  region                      = var.region
  instance_type               = var.instance_type
  iam_instance_profile        = var.instance_profile
  subnet_id                   = var.subnet_id
  associate_public_ip_address = true # CodeBuild (outside your VPC) reaches WinRM over the public IP
  ami_name                    = "packer-lab-iis-${local.timestamp}"

  # WinRM over HTTPS. Packer fetches the Administrator password via GetPasswordData.
  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_use_ssl  = true
  winrm_insecure = true
  winrm_timeout  = "20m"
  user_data_file = "../scripts/bootstrap_winrm.txt"

  # Newest Windows Server 2022 base AMI from Amazon (same filter idea as Frontline's base.pkr.hcl)
  source_ami_filter {
    filters = {
      name                = "Windows_Server-2022-English-Full-Base-*"
      virtualization-type = "hvm"
      root-device-type    = "ebs"
    }
    most_recent = true
    owners      = ["amazon"]
  }

  launch_block_device_mappings {
    device_name           = "/dev/sda1"
    volume_size           = 30
    volume_type           = "gp3"
    delete_on_termination = true
  }

  tags = {
    Name    = "packer-lab-iis"
    AmiType = "Lab"
    Drop    = var.drop_key
  }
  run_tags = {
    Name       = "packer-lab-bake-windows-2022"
    Created_by = "packer"
  }
}

build {
  sources = ["source.amazon-ebs.lab"]

  # The `ansible` provisioner runs Ansible on the CodeBuild container and connects to the
  # temp instance over WinRM (ansible + pywinrm are installed in buildspec.yml).
  provisioner "ansible" {
    playbook_file = "../ansible/playbook.yml"
    user          = "Administrator"
    use_proxy     = false
    extra_arguments = [
      "-e", "ansible_connection=winrm",
      "-e", "ansible_winrm_scheme=https",
      "-e", "ansible_winrm_port=5986",
      "-e", "ansible_winrm_transport=ntlm",
      "-e", "ansible_winrm_server_cert_validation=ignore",
      "-e", "ansible_password=${build.Password}",
      "-e", "drop_bucket=${var.drop_bucket}",
      "-e", "drop_key=${var.drop_key}",
    ]
  }

  # Generalize the image before Packer snapshots it (same command Frontline's base.pkr.hcl runs)
  provisioner "powershell" {
    inline = ["& \"$env:ProgramFiles\\Amazon\\EC2Launch\\EC2Launch.exe\" sysprep --clean"]
  }
}
