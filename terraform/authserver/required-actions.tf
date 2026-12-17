# ── Disable all required actions of the zeta-guard realm ─────────────────────
# Users of this realm log in via SMC-B or SekIDP only; ZETA Guard uses none of
# the built-in required actions. An enabled one can be started by any client
# through the kc_action parameter (application initiated action), e.g.
# UPDATE_PASSWORD would give a SekIDP-only identity a local password.
# VERIFY_PROFILE must stay off for the headless mobile login (sekidp.tf).
#
# The list is the set of required-action providers of Keycloak 26.6; the
# provider rejects an alias the server does not know. After a Keycloak upgrade,
# compare it with GET /admin/realms/zeta-guard/authentication/required-actions.
#
# Built-in actions need no import: the provider updates them in place (PUT) and
# registers an unregistered one first. Removing an entry from this map deletes
# (unregisters) that action in Keycloak, which also keeps it from running.

locals {
  disabled_required_actions = {
    CONFIGURE_RECOVERY_AUTHN_CODES = "Recovery Authentication Codes"
    CONFIGURE_TOTP                 = "Configure OTP"
    TERMS_AND_CONDITIONS           = "Terms and Conditions"
    UPDATE_EMAIL                   = "Update Email"
    UPDATE_PASSWORD                = "Update Password"
    UPDATE_PROFILE                 = "Update Profile"
    VERIFY_EMAIL                   = "Verify Email"
    VERIFY_PROFILE                 = "Verify Profile"
    delete_account                 = "Delete Account"
    delete_credential              = "Delete Credential"
    idp_link                       = "Linking Identity Provider"
    update_user_locale             = "Update User Locale"
    webauthn-register              = "Webauthn Register"
    webauthn-register-passwordless = "Webauthn Register Passwordless"
  }
}

resource "keycloak_required_action" "disabled" {
  for_each       = local.disabled_required_actions
  realm_id       = keycloak_realm.zeta_realm.id
  alias          = each.key
  name           = each.value
  enabled        = false
  default_action = false
}

# VERIFY_PROFILE was managed in sekidp.tf (only with enable_sekidp = true).
moved {
  from = keycloak_required_action.verify_profile_disabled[0]
  to   = keycloak_required_action.disabled["VERIFY_PROFILE"]
}
