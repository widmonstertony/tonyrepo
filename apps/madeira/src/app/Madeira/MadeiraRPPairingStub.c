#include "MadeiraRPPairing.h"
#include <stdlib.h>
#include <string.h>

static char *dup_err(const char *msg) {
    return msg ? strdup(msg) : NULL;
}

MadeiraRPPairing *madeira_rppairing_new(const char *name, char **error) {
    (void)name;
    if (error) *error = dup_err("Remote pairing is disabled in the iOS 16 jailbreak build");
    return NULL;
}

uint16_t madeira_rppairing_port(const MadeiraRPPairing *session) { (void)session; return 0; }
const char *madeira_rppairing_service_name(const MadeiraRPPairing *session) { (void)session; return ""; }
size_t madeira_rppairing_txt_count(const MadeiraRPPairing *session) { (void)session; return 0; }
const char *madeira_rppairing_txt_key(const MadeiraRPPairing *session, size_t index) { (void)session; (void)index; return NULL; }
const char *madeira_rppairing_txt_value(const MadeiraRPPairing *session, size_t index) { (void)session; (void)index; return NULL; }

int32_t madeira_rppairing_accept(const MadeiraRPPairing *session,
                                 MadeiraRPPairingPinCallback pin_callback, void *pin_context,
                                 uint8_t **out_plist, size_t *out_len,
                                 char **out_device_name, char **error) {
    (void)session; (void)pin_callback; (void)pin_context;
    if (out_plist) *out_plist = NULL;
    if (out_len) *out_len = 0;
    if (out_device_name) *out_device_name = NULL;
    if (error) *error = dup_err("Remote pairing is disabled in the iOS 16 jailbreak build");
    return 1;
}

void madeira_rppairing_cancel(const MadeiraRPPairing *session) { (void)session; }
void madeira_rppairing_free(MadeiraRPPairing *session) { (void)session; }
void madeira_rppairing_bytes_free(uint8_t *bytes, size_t len) { (void)len; free(bytes); }
void madeira_rppairing_string_free(char *string) { free(string); }

int32_t madeira_rppairing_install_profile(const uint8_t *pairing, size_t pairing_len,
                                          const char *host, uint16_t port,
                                          const uint8_t *profile, size_t profile_len,
                                          uint32_t timeout_seconds, char **error) {
    (void)pairing; (void)pairing_len; (void)host; (void)port;
    (void)profile; (void)profile_len; (void)timeout_seconds;
    if (error) *error = dup_err("Profile installation is disabled in the iOS 16 jailbreak build");
    return 3;
}

int32_t madeira_rppairing_reopen_app(const uint8_t *pairing, size_t pairing_len,
                                     const char *host, uint16_t port,
                                     const char *bundle_id, int32_t pid,
                                     MadeiraRPPairingReadyCallback ready, void *context,
                                     uint32_t *out_pid, char **error) {
    (void)pairing; (void)pairing_len; (void)host; (void)port;
    (void)bundle_id; (void)pid; (void)ready; (void)context;
    if (out_pid) *out_pid = 0;
    if (error) *error = dup_err("App reopen helper is disabled in the iOS 16 jailbreak build");
    return 3;
}

int32_t madeira_apple_sign_in(const char *apple_id, const char *password,
                              const char *anisette_server,
                              const uint8_t *identity, size_t identity_len,
                              const uint8_t *provisioning, size_t provisioning_len,
                              MadeiraAppleTwoFactorCallback two_factor, void *context,
                              char **result, char **error) {
    (void)apple_id; (void)password; (void)anisette_server;
    (void)identity; (void)identity_len; (void)provisioning; (void)provisioning_len;
    (void)two_factor; (void)context;
    if (result) *result = NULL;
    if (error) *error = dup_err("Apple sign-in is disabled in the iOS 16 jailbreak build");
    return 3;
}
