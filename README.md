# Packer + CodeBuild + Ansible lab (Windows Server 2022)

A small version of Frontline's flow: **start-build → CodeBuild → Packer → temp Windows EC2 → Ansible over WinRM (installs an offline drop from S3 into IIS) → AMI**.

| Lab piece | Frontline equivalent |
|---|---|
| `cloudformation/lab.yml` | `fl-plat-base-ami-build` project + roles |
| `buildspec.yml` | `Packer/cicd/buildspec.yml` |
| `packer/lab.pkr.hcl` | `base.pkr.hcl` / `quick.pkr.hcl` |
| `scripts/bootstrap_winrm.txt` | EC2 user data that enables WinRM |
| `ansible/playbook.yml` | `ansible_playbooks_sre` playbook |
| `drops/site-1.0.zip` in S3 | Octopus offline-drop zip |
| `BuilderInstanceProfile` | `Concourse_AMI_builder` |
| `aws codebuild start-build` | the Octopus step 2 script |

Use a **sandbox account** (not Integrations). Needs AWS CLI v2 (configured, admin-like rights) and Python 3. A default VPC must exist in the region.

## Steps

1. **Deploy the stack**:
   ```
   aws cloudformation deploy --stack-name packer-lab --template-file cloudformation/lab.yml --capabilities CAPABILITY_IAM
   aws cloudformation describe-stacks --stack-name packer-lab --query "Stacks[0].Outputs"
   ```
   Note the `BucketName` output.
2. **Upload drop + source**: `./scripts/publish.sh <BucketName> 1.0` (Git Bash or WSL on Windows).
3. **Start the build**: `aws codebuild start-build --project-name packer-lab-build`
   Watch CodeBuild > Build history. A Windows bake takes roughly 20-30 min.
4. **Watch the temp instance** in EC2 (`packer-lab-bake-windows-2022`). Packer also creates a temporary key pair and security group (port 5986 open), and deletes them at the end.
5. **Find the AMI**: EC2 > AMIs, `packer-lab-iis-<timestamp>`, tag `AmiType=Lab`.
6. **Test it**: launch an instance from the AMI with a security group allowing port 80; open `http://<public-ip>/` and see "Packer Lab / Drop version 1.0".
7. **New release**: `./scripts/publish.sh <BucketName> 2.0`, then start a build with `--environment-variables-override name=PKR_VAR_drop_key,value=drops/site-2.0.zip,type=PLAINTEXT` (the script prints it).

## Things to try
- Break a task in the playbook and watch `-on-error=cleanup` terminate the temp instance.
- Remove `iam_instance_profile` and watch the S3 download fail.
- Override `PKR_VAR_instance_type` at start-build, as Octopus does.

## Cleanup (avoid charges)
- Deregister AMIs and delete their snapshots.
- `aws s3 rm s3://<BucketName> --recursive`
- `aws cloudformation delete-stack --stack-name packer-lab`

## Caveats
- **Not run by me.** I haven't tested any of this against a live account; expect small fixes. Likeliest trouble spots: WinRM connection from CodeBuild (the temp security group and public IP must be reachable), `ansible_winrm_transport` (try `basic` if `ntlm` fails), and the `sysprep` command syntax (copied in spirit from Frontline's template; check your EC2Launch version).
- `Read-S3Object` assumes AWS Tools for PowerShell are on the Amazon Windows AMI; if missing, install the module in the playbook.
- Cost: a t3.medium Windows instance for ~30 min is roughly a few cents to tens of cents, plus snapshot storage for the AMI.
