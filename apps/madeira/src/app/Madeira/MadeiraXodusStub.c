#include "MadeiraXodus.h"
#include <stdlib.h>
#include <string.h>

static char *xodus_dup(const char *s) { return s ? strdup(s) : NULL; }

int32_t madeira_xodus_init(const char *home_dir, const char *runtime_dir, char **error) {
    (void)home_dir; (void)runtime_dir;
    if (error) *error = xodus_dup("Xbox/Xodus support is disabled in this iOS 16 build");
    return -1;
}
int32_t madeira_xodus_is_signed_in(void) { return 0; }
uint16_t madeira_xodus_tcp_port(void) { return 0; }
char *madeira_xodus_ipc_key(void) { return NULL; }
char *madeira_xodus_account_json(void) { return NULL; }
void madeira_xodus_sign_out(void) {}
char *madeira_xodus_login_url(const char *market) { (void)market; return NULL; }

int32_t madeira_xodus_exchange_da_token(const char *da_json, int32_t finish,
                                        char **inline_auth_url, char **error) {
    (void)da_json; (void)finish;
    if (inline_auth_url) *inline_auth_url = NULL;
    if (error) *error = xodus_dup("Xbox/Xodus support is disabled in this iOS 16 build");
    return -1;
}

int32_t madeira_xodus_fetch_library(const char *market, char **out_json, char **error) {
    (void)market;
    if (out_json) *out_json = NULL;
    if (error) *error = xodus_dup("Xbox/Xodus support is disabled in this iOS 16 build");
    return -1;
}

int32_t madeira_xodus_install_game(const char *product_id, const char *destination,
                                   const char *market, MadeiraXodusProgressCallback progress,
                                   void *context, const volatile int32_t *cancel_flag,
                                   char **out_manifest_json, char **error) {
    (void)product_id; (void)destination; (void)market;
    (void)progress; (void)context; (void)cancel_flag;
    if (out_manifest_json) *out_manifest_json = NULL;
    if (error) *error = xodus_dup("Xbox/Xodus support is disabled in this iOS 16 build");
    return -1;
}

int32_t madeira_xodus_prepare_launch(const char *game_dir, const char *market, char **error) {
    (void)game_dir; (void)market; (void)error;
    return 0;
}

int32_t madeira_xodus_finish_launch(const char *game_dir, char **error) {
    (void)game_dir; (void)error;
    return 0;
}

void madeira_xodus_string_free(char *s) { free(s); }
