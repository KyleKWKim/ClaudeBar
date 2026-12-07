# Code signing identity for local builds. Sourced, never executed.
#
# Order: CODE_SIGN_IDENTITY if set, then the self-signed "ClaudeBar Local
# Signing" certificate (scripts/create-signing-cert.sh), then an Apple
# Development certificate, then ad-hoc ("-").
#
# A stable identity matters: a login-keychain item's ACL is bound to it, so
# with ad-hoc signing every rebuild is a "new app" and macOS asks for the
# keychain password again. Untrusted self-signed certificates sign fine for
# local use, so the search includes invalid identities.
resolve_identity() {
    if [ -n "${CODE_SIGN_IDENTITY:-}" ]; then
        echo "$CODE_SIGN_IDENTITY"
        return
    fi
    local id
    id=$(security find-identity -p codesigning 2>/dev/null \
        | awk '/"ClaudeBar Local Signing"/ {print $2; exit}')
    if [ -z "$id" ]; then
        id=$(security find-identity -v -p codesigning 2>/dev/null \
            | awk '/"Apple Development/ {print $2; exit}')
    fi
    echo "${id:--}"
}
