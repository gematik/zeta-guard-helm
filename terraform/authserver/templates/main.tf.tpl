terraform {
  # >= 1.9  for cross-variable references in variable validation
  # >= 1.10 for ephemeral input variables (keycloak_username/keycloak_password)
  # >= 1.11 for write-only arguments (client_secret_wo in identity-providers.tf,
  #         password_wo in realm.tf)
  required_version = ">= 1.11"

  required_providers {
    keycloak = {
      source  = "keycloak/keycloak"
      # 5.9+ is needed for the write-only client_secret_wo argument on the SMC-B
      # identity provider, 5.11+ for password_wo on the realm's SMTP server.
      version = ">= 5.11.0"
    }
    external = {
      source  = "hashicorp/external"
      version = "~> 2.3"
    }
  }

  {{BACKEND_BLOCK}}
}
