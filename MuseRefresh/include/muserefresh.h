// MuseRefresh: on-device 7-day profile refresh (Rust, see MuseRefresh/src/lib.rs).
// All strings are JSON. Strings returned by mr_* are freed with mr_free.
#pragma once
#ifdef __cplusplus
extern "C" {
#endif

// 2FA: params as JSON in, answer JSON out ({"code":"123456"} / {"devices":true} /
// {"sms":1} / {"resend":true}), or NULL to cancel. Called on a background thread.
typedef const char *_Nullable (*mr_code_cb)(void *_Nullable ctx, const char *_Nonnull params_json);

// Full refresh (blocking). Returns {"ok":bool,"stage":..,"error":..,"expires":unix,...}
char *_Nonnull mr_refresh(const char *_Nonnull config_json, mr_code_cb _Nullable cb, void *_Nullable ctx);

// Signs the .ipa at "ipa_path" with "signing" (from the Muse Installer) and installs it
// over Muse (blocking). iOS may close Muse before it returns.
char *_Nonnull mr_update(const char *_Nonnull config_json, mr_code_cb _Nullable cb, void *_Nullable ctx);

// Only checks the VPN + pairing file (blocking).
char *_Nonnull mr_check_device(const char *_Nonnull config_json);

// Starts the WireGuard loopback reflector (once) and returns
// {"ok":true,"config":"<tunnel for the WireGuard app>","running":bool}. In: {"data_dir":"..."}.
char *_Nonnull mr_wg_start(const char *_Nonnull config_json);

void mr_free(char *_Nullable s);

#ifdef __cplusplus
}
#endif
