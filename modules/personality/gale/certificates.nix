{ config, ... }:
{
  # Create or replace a value using;
  # maintainers/deploy.nu edit-secret gale <name>
  proesmans.secrets.cloudflare-zones-key = {
    rotate = "Cloudflare: My Profile > API Tokens, roll the token with READ on all zones";
  };
  proesmans.secrets.cloudflare-proesmans-key = {
    rotate = "Cloudflare: My Profile > API Tokens, roll the token with DNS WRITE on zone proesmans.eu";
  };

  # NOTE; Validation through DNS works before the domain points at this host, so the certificate is ready at the cutover.
  security.acme = {
    acceptTerms = true;
    defaults = {
      email = "bproesmans@hotmail.com";
      dnsProvider = "cloudflare";
      credentialFiles."CLOUDFLARE_ZONE_API_TOKEN_FILE" =
        config.proesmans.secrets.cloudflare-zones-key.path;
      credentialFiles."CLOUDFLARE_DNS_API_TOKEN_FILE" =
        config.proesmans.secrets.cloudflare-proesmans-key.path;
      # Ask an external resolver, because verification looks at the public DNS records.
      dnsResolver = "1.1.1.1:53";
    };
  };

  # Keeps the certificates over a reboot; Let's Encrypt limits how often it issues the same one.
  preservation.preserveAt.${config.proesmans.ephemeral.stateRoot}.directories = [
    {
      directory = "/var/lib/acme";
      user = config.users.users.acme.name;
      group = config.users.groups.acme.name;
      mode = "0755";
    }
  ];
}
