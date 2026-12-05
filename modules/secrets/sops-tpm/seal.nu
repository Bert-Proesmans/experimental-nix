# Seals the age secret key on stdin (as written by `age-keygen`) to the TPM of this machine, as the credential that
# `LoadCredentialEncrypted=` of sops-install-secrets.service decrypts. Overwrites a previous seal.
#
#   age-keygen | seal-sops-age-key          # a new identity; add its public key to .sops.yaml and re-encrypt
#   ssh-to-age -private-key -i key | seal-sops-age-key
#
# SEAL_CREDENTIAL_NAME and SEAL_CREDENTIAL_FILE come from the module.
def main [] {
  let key = ^cat | into string
  if not ($key | lines | any {|line| $line | str starts-with "AGE-SECRET-KEY-1" }) {
    error make { msg: "stdin is not an age secret key (no AGE-SECRET-KEY-1 line)" }
  }

  let target = $env.SEAL_CREDENTIAL_FILE
  let staging = $"($target).new"
  mkdir ($target | path dirname)

  # The name is part of what the TPM authenticates: the unit asks for the same name, or the credential is refused.
  $key | ^systemd-creds encrypt --with-key=tpm2 $"--name=($env.SEAL_CREDENTIAL_NAME)" - $staging
  ^chmod 0600 $staging
  mv --force $staging $target
}
