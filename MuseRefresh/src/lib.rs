//! MuseRefresh: keeps a sideloaded Muse alive on a free Apple ID without a PC.
//!
//! A free Apple ID gives 7-day provisioning profiles. The app's signature (the
//! development certificate) stays valid much longer, so a refresh only has to:
//!   1. sign in to the Apple ID (anisette state is kept, so 2FA is rare),
//!   2. download a fresh team provisioning profile for Muse's app ID,
//!   3. install it on this same iPhone through `misagent`, reached over the
//!      loopback VPN (the free WireGuard app + our reflector in `wg`, or LocalDevVPN)
//!      with the device's pairing file.
//! Nothing is re-signed or reinstalled, so Muse keeps running while it refreshes.
//!
//! Exposed to Swift as a tiny C API (see `include/muserefresh.h`): every call
//! takes and returns JSON strings; strings returned by us are freed with
//! `mr_free`.

pub mod wg;

use std::ffi::{CStr, CString, c_char, c_void};
use std::net::{IpAddr, SocketAddr};
use std::path::PathBuf;
use std::sync::Once;

use idevice::IdeviceService;
use idevice::RsdService;
use idevice::misagent::MisagentClient;
use idevice::pairing_file::PairingFile;
use idevice::provider::TcpProvider;
use idevice::remote_pairing::{
    RemotePairingClient, RpPairingFile, RpPairingSocket, connect_tls_psk_tunnel_native,
};
use idevice::rsd::RsdHandshake;
use isideload::anisette::remote_v3::{ANISETTE_STATE_KEY, DEFAULT_ANISETTE_V3_URL, RemoteV3AnisetteProvider};
use isideload::auth::apple_account::{
    AppleAccount, TwoFactorCallbackParams, TwoFactorCallbackResponse,
};
use isideload::dev::app_ids::AppIdsApi;
use isideload::dev::developer_session::DeveloperSession;
use isideload::dev::teams::TeamsApi;
use isideload::util::fs_storage::FsStorage;
use serde::{Deserialize, Serialize};

/// What Swift sends to `mr_refresh`.
#[derive(Deserialize)]
struct Config {
    /// Folder for anisette state (Application Support/MuseRefresh).
    data_dir: String,
    email: String,
    password: String,
    /// Muse's bundle id as installed, e.g. `space.usemuse.muse.ABCDE12345`.
    bundle_id: String,
    /// Raw pairing file: RPPairing (iOS 26.4+/27) or classic lockdown plist.
    pairing_file: String,
    /// The loopback VPN's device address (LocalDevVPN: 10.7.0.1).
    #[serde(default = "default_ip")]
    device_ip: String,
    /// remotepairingd port (Bonjour `_remotepairing._tcp`), RPPairing only.
    #[serde(default = "default_rp_port")]
    rp_port: u16,
    #[serde(default)]
    anisette_url: Option<String>,
    /// Remove older profiles of the same app ID after installing the new one.
    #[serde(default = "yes")]
    cleanup: bool,
    /// Update only: the downloaded .ipa.
    #[serde(default)]
    ipa_path: Option<String>,
    /// Update only: the certificate key from the Muse Installer (MuseSigning.plist).
    #[serde(default)]
    signing: Option<Signing>,
}

#[derive(Deserialize)]
struct Signing {
    #[serde(default)]
    email: Option<String>,
    machine_name: String,
    /// PKCS#8 DER, base64.
    private_key: String,
    /// From the Muse Installer (first install only): the anisette server iloader uses on
    /// that PC and its anisette identity (base64), so the phone logs in exactly like iloader.
    #[serde(default)]
    anisette_url: Option<String>,
    #[serde(default)]
    anisette_state: Option<String>,
}

fn default_ip() -> String {
    "10.7.0.1".into()
}
fn default_rp_port() -> u16 {
    49152
}
fn yes() -> bool {
    true
}

#[derive(Serialize, Default)]
struct Outcome {
    ok: bool,
    /// Stage that failed: login, team, appid, profile, device, install.
    #[serde(skip_serializing_if = "Option::is_none")]
    stage: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    /// New expiry as unix seconds.
    #[serde(skip_serializing_if = "Option::is_none")]
    expires: Option<i64>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    installed: Vec<String>,
    removed: usize,
}

impl Outcome {
    fn fail(stage: &'static str, e: impl std::fmt::Display) -> Self {
        Outcome {
            ok: false,
            stage: Some(stage),
            error: Some(e.to_string()),
            ..Default::default()
        }
    }
}

/// Swift's 2FA handler: gets the params as JSON, blocks until the user answers,
/// returns JSON `{"code":"123456"}`, `{"devices":true}`, `{"sms":<id>}`,
/// `{"resend":true}` or NULL to abort. The returned string stays owned by Swift
/// until the next call.
pub type CodeCallback = extern "C" fn(ctx: *mut c_void, params_json: *const c_char) -> *const c_char;

#[derive(Clone, Copy)]
struct Cb {
    f: Option<CodeCallback>,
    ctx: usize,
}
// The callback is only called from the refresh thread while Swift waits.
unsafe impl Send for Cb {}
unsafe impl Sync for Cb {}

impl Cb {
    fn ask(&self, params: &TwoFactorCallbackParams) -> TwoFactorCallbackResponse {
        let Some(f) = self.f else {
            return TwoFactorCallbackResponse::Abort;
        };
        let json = serde_json::to_string(params).unwrap_or_else(|_| "{}".into());
        let c = CString::new(json).unwrap_or_default();
        let r = f(self.ctx as *mut c_void, c.as_ptr());
        if r.is_null() {
            return TwoFactorCallbackResponse::Abort;
        }
        let s = unsafe { CStr::from_ptr(r) }.to_string_lossy().into_owned();
        let v: serde_json::Value = serde_json::from_str(&s).unwrap_or_default();
        if let Some(code) = v.get("code").and_then(|c| c.as_str()) {
            TwoFactorCallbackResponse::SubmitCode(code.trim().to_string())
        } else if let Some(id) = v.get("sms").and_then(|c| c.as_u64()) {
            TwoFactorCallbackResponse::SendSms(id as u32)
        } else if v.get("devices").is_some() {
            TwoFactorCallbackResponse::SendToDevices
        } else if v.get("resend").is_some() {
            TwoFactorCallbackResponse::ResendCode
        } else {
            TwoFactorCallbackResponse::Abort
        }
    }
}

static INIT: Once = Once::new();

fn init() {
    #[allow(deprecated)]
    INIT.call_once(|| {
        let _ = rustls::crypto::ring::default_provider().install_default();
        let _ = isideload::init();
    });
}

/// Anisette servers, tried in order: the user's own (if set), iloader's two, SideStore's.
fn anisette_urls(cfg: &Config) -> Vec<String> {
    let mut v: Vec<String> = cfg.anisette_url.iter().filter(|u| !u.is_empty()).cloned().collect();
    // the server iloader used on the PC (mac-ani.jkcoxson.com by default) comes first
    if let Some(u) = cfg.signing.as_ref().and_then(|s| s.anisette_url.clone()).filter(|u| !u.is_empty()) {
        if !v.iter().any(|x| x.trim_end_matches('/') == u.trim_end_matches('/')) {
            v.push(u);
        }
    }
    for u in ["https://mac-ani.jkcoxson.com", DEFAULT_ANISETTE_V3_URL, "https://ani2.iloader.app", "https://ani.sidestore.io"] {
        if !v.iter().any(|x| x.trim_end_matches('/') == u) {
            v.push(u.to_string());
        }
    }
    v
}

fn anisette(cfg: &Config, url: &str) -> Result<RemoteV3AnisetteProvider, String> {
    use base64::Engine as _;
    use isideload::util::storage::SideloadingStorage as _;
    // each server keeps its own provisioning state
    let host: String = url
        .trim_start_matches("https://")
        .trim_start_matches("http://")
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '.' { c } else { '_' })
        .collect();
    // "anisette4": fresh state; earlier builds never got the PC identity (wrong key name)
    let dir = PathBuf::from(&cfg.data_dir).join("anisette4").join(host);
    let _ = std::fs::create_dir_all(&dir);
    // Start from the PC's anisette identity (the machine Apple knows from iloader), once.
    // After that the state lives here on the phone and the PC is never needed again.
    let storage = FsStorage::new(dir.clone());
    if let Some(state) = cfg.signing.as_ref().and_then(|s| s.anisette_state.as_deref()) {
        // isideload keeps it under ANISETTE_STATE_KEY ("ani_state")
        if matches!(storage.retrieve_data(ANISETTE_STATE_KEY), Ok(None)) {
            if let Ok(bytes) = base64::engine::general_purpose::STANDARD.decode(state.trim()) {
                let _ = storage.store_data(ANISETTE_STATE_KEY, &bytes);
            }
        }
    }
    // serial "0" exactly like iloader
    RemoteV3AnisetteProvider::new(url, Box::new(storage), "0".to_string())
        .map_err(|e| e.to_string())
}

/// Wrong password, cancelled 2FA and the like: another anisette server won't help.
fn is_account_error(e: &str) -> bool {
    let l = e.to_lowercase();
    ["abort", "-20101", "-22406", "has been locked", "account is locked", "locked for security"]
        .iter()
        .any(|k| l.contains(k))
}

/// "x•••p@gmail.com": enough to see which Apple ID was used, without showing it all.
fn mask_email(e: &str) -> String {
    match e.split_once('@') {
        Some((u, d)) if !u.is_empty() => {
            let first = u.chars().next().unwrap();
            let last = u.chars().last().unwrap();
            format!("{first}•••{last}@{d} ({} chars)", e.chars().count())
        }
        _ => format!("(not an email, {} chars)", e.chars().count()),
    }
}

/// Last line of an error chain ("Auth error -20970: ...").
fn short(e: &str) -> String {
    e.lines()
        .map(|l| l.trim().trim_start_matches(|c: char| !c.is_alphanumeric() && c != '-'))
        .filter(|l| l.contains("error") || l.contains("Error") || l.contains("failed"))
        .last()
        .unwrap_or(e)
        .to_string()
}

async fn login(cfg: &Config, cb: Cb) -> Result<AppleAccount, String> {
    let mut errors = Vec::new();
    let email = cfg.email.trim().to_lowercase();
    let pc_identity = cfg.signing.as_ref().is_some_and(|s| s.anisette_state.is_some());
    errors.push(format!(
        "Apple ID {} · PC anisette identity: {}",
        mask_email(&email),
        if pc_identity { "yes" } else { "no" }
    ));
    for url in anisette_urls(cfg) {
        let ask = move |p: TwoFactorCallbackParams| {
            let cb = cb;
            async move {
                // the Swift side blocks on a semaphore; keep that off the async workers
                let r = tokio::task::spawn_blocking(move || cb.ask(&p))
                    .await
                    .unwrap_or(TwoFactorCallbackResponse::Abort);
                Ok::<_, rootcause::Report>(r)
            }
        };
        let provider = match anisette(cfg, &url) {
            Ok(p) => p,
            Err(e) => {
                errors.push(format!("{url}: {e}"));
                continue;
            }
        };
        // same as iloader: Apple ID in lowercase (SRP uses it as typed, -20970 otherwise)
        match AppleAccount::builder(&email)
            .anisette_provider(provider)
            .login(&cfg.password, ask)
            .await
        {
            Ok(a) => return Ok(a),
            Err(e) => {
                let e = e.to_string();
                if is_account_error(&e) {
                    errors.push(e);
                    return Err(errors.join("\n"));
                }
                errors.push(format!("{url}: {}", short(&e)));
            }
        }
    }
    Err(errors.join("\n"))
}

/// Profiles to install: the main app ID plus any extension IDs under it.
async fn fetch_profiles(
    session: &mut DeveloperSession,
    bundle_id: &str,
) -> Result<(Vec<(String, Vec<u8>)>, Option<i64>), (&'static str, String)> {
    let teams = session
        .list_teams()
        .await
        .map_err(|e| ("team", e.to_string()))?;
    // the app ID tells us which team owns it; free accounts have exactly one
    for team in teams {
        let ids = match session.list_app_ids(&team, None).await {
            Ok(r) => r.app_ids,
            Err(e) => return Err(("appid", e.to_string())),
        };
        let wanted: Vec<_> = ids
            .into_iter()
            .filter(|a| {
                a.identifier == bundle_id || a.identifier.starts_with(&format!("{bundle_id}."))
            })
            .collect();
        if wanted.is_empty() {
            continue;
        }
        let mut out = Vec::new();
        let mut expires = None;
        for app in wanted {
            let p = session
                .download_team_provisioning_profile(&team, &app, None)
                .await
                .map_err(|e| ("profile", e.to_string()))?;
            if app.identifier == bundle_id {
                let t: std::time::SystemTime = p.date_expire.into();
                expires = t
                    .duration_since(std::time::UNIX_EPOCH)
                    .ok()
                    .map(|d| d.as_secs() as i64);
            }
            out.push((app.identifier.clone(), p.encoded_profile.as_ref().to_vec()));
        }
        return Ok((out, expires));
    }
    Err((
        "appid",
        format!("No app ID {bundle_id} on this Apple ID. Was Muse installed with a different Apple ID?"),
    ))
}

/// The `application-identifier` (minus team prefix) and UUID inside a profile.
fn profile_info(bytes: &[u8]) -> Option<(String, String)> {
    let start = find(bytes, b"<?xml")?;
    let end = find(bytes, b"</plist>")? + b"</plist>".len();
    let dict: plist::Dictionary = plist::from_bytes(&bytes[start..end]).ok()?;
    let uuid = dict.get("UUID")?.as_string()?.to_string();
    let appid = dict
        .get("Entitlements")?
        .as_dictionary()?
        .get("application-identifier")?
        .as_string()?;
    let appid = appid.split_once('.').map(|(_, b)| b).unwrap_or(appid);
    Some((appid.to_string(), uuid))
}

fn find(hay: &[u8], needle: &[u8]) -> Option<usize> {
    hay.windows(needle.len()).position(|w| w == needle)
}

/// A live connection to this iPhone's own services, over LocalDevVPN.
enum Conn {
    /// RPPairing tunnel (iOS 17.4+, the only way on 26.4+ / 27). The adapter must outlive
    /// every client made from it.
    Rp {
        adapter: idevice::tcp::handle::AdapterHandle,
        hs: RsdHandshake,
    },
    /// Classic lockdown pairing (iOS up to 26.x).
    Lockdown(TcpProvider),
}

impl Conn {
    async fn misagent(&mut self) -> Result<MisagentClient, String> {
        match self {
            Conn::Rp { adapter, hs } => MisagentClient::connect_rsd(adapter, hs)
                .await
                .map_err(|e| format!("misagent: {e}")),
            Conn::Lockdown(p) => tokio::time::timeout(
                std::time::Duration::from_secs(10),
                MisagentClient::connect(p),
            )
            .await
            .map_err(|_| "Timed out reaching the iPhone. Is LocalDevVPN on?".to_string())?
            .map_err(|e| format!("misagent: {e}")),
        }
    }

    /// Uploads a signed .app to PublicStaging and installs it (installation_proxy).
    async fn install_app(&mut self, app: &std::path::Path) -> Result<(), String> {
        use isideload::sideload::install;
        match self {
            Conn::Rp { adapter, hs } => install::install_app_rsd(adapter, hs, app, |_| {})
                .await
                .map_err(|e| e.to_string()),
            Conn::Lockdown(p) => install::install_app(p, app, |_| {})
                .await
                .map_err(|e| e.to_string()),
        }
    }
}

async fn connect(cfg: &Config) -> Result<Conn, String> {
    let ip: IpAddr = cfg.device_ip.parse().map_err(|e| format!("bad device ip: {e}"))?;
    let bytes = cfg.pairing_file.as_bytes();
    // iloader / the Muse Installer write one plist with both the RPPairing and the
    // lockdown keys. RPPairing first, lockdown as fallback.
    let rp = RpPairingFile::from_bytes(bytes).ok();
    let lockdown = PairingFile::from_bytes(bytes).ok();
    let mut errors = Vec::new();
    if let Some(rp) = rp {
        match rp_connect(ip, cfg.rp_port, rp).await {
            Ok(c) => return Ok(c),
            Err(e) => errors.push(e),
        }
    }
    if let Some(pf) = lockdown {
        let mut c = Conn::Lockdown(TcpProvider {
            addr: ip,
            scope_id: None,
            pairing_file: pf,
            label: "Muse".into(),
        });
        // prove the lockdown path works before handing it out
        match c.misagent().await {
            Ok(_) => return Ok(c),
            Err(e) => errors.push(e),
        }
    }
    if errors.is_empty() {
        return Err("Pairing file unreadable".into());
    }
    Err(errors.join(" / "))
}

/// RPPairing: tunnel through remotepairingd, then RSD.
async fn rp_connect(ip: IpAddr, rp_port: u16, mut rp: RpPairingFile) -> Result<Conn, String> {
    let addr = SocketAddr::new(ip, rp_port);
    let stream = tokio::time::timeout(
        std::time::Duration::from_secs(8),
        tokio::net::TcpStream::connect(addr),
    )
    .await
    .map_err(|_| "Timed out reaching the iPhone. Is LocalDevVPN on?".to_string())?
    .map_err(|e| format!("Can't reach the iPhone ({e}). Is LocalDevVPN on?"))?;
    let mut rpc = RemotePairingClient::new(RpPairingSocket::new(stream), "Muse");
    // an empty PIN: never start a new pairing from here, only verify the file
    rpc.connect(&mut rp, async || String::new())
        .await
        .map_err(|e| format!("Pairing file rejected: {e}"))?;
    let port = rpc.create_tcp_listener().await.map_err(|e| e.to_string())?;
    let tstream = tokio::net::TcpStream::connect(SocketAddr::new(ip, port))
        .await
        .map_err(|e| format!("tunnel: {e}"))?;
    let tunnel = connect_tls_psk_tunnel_native(tstream, rpc.encryption_key())
        .await
        .map_err(|e| format!("tunnel: {e}"))?;
    let client_ip: IpAddr = tunnel.info.client_address.parse().map_err(|e| format!("{e}"))?;
    let server_ip: IpAddr = tunnel.info.server_address.parse().map_err(|e| format!("{e}"))?;
    let mtu = tunnel.info.mtu as usize;
    let rsd_port = tunnel.info.server_rsd_port;
    let mut adapter =
        idevice::tcp::adapter::Adapter::new(Box::new(tunnel.into_inner()), client_ip, server_ip);
    adapter.set_mss(mtu.min(8192) - 60);
    let mut adapter = adapter.to_async_handle();
    let rsd = adapter.connect(rsd_port).await.map_err(|e| format!("rsd: {e}"))?;
    let hs = RsdHandshake::new(rsd).await.map_err(|e| format!("rsd: {e}"))?;
    Ok(Conn::Rp { adapter, hs })
}

async fn refresh(cfg: Config, cb: Cb) -> Outcome {
    let mut account = match login(&cfg, cb).await {
        Ok(a) => a,
        Err(e) => return Outcome::fail("login", e),
    };
    let mut session = match DeveloperSession::from_account(&mut account).await {
        Ok(s) => s,
        Err(e) => return Outcome::fail("login", e),
    };
    let (profiles, expires) = match fetch_profiles(&mut session, &cfg.bundle_id).await {
        Ok(p) => p,
        Err((stage, e)) => return Outcome::fail(stage, e),
    };

    let mut conn = match connect(&cfg).await {
        Ok(c) => c,
        Err(e) => return Outcome::fail("device", e),
    };
    let mut client = match conn.misagent().await {
        Ok(c) => c,
        Err(e) => return Outcome::fail("device", e),
    };

    let mut out = Outcome {
        ok: true,
        expires,
        ..Default::default()
    };
    let mut new_uuids = Vec::new();
    for (id, bytes) in &profiles {
        if let Some((_, uuid)) = profile_info(bytes) {
            new_uuids.push(uuid);
        }
        if let Err(e) = client.install(bytes.clone()).await {
            return Outcome::fail("install", format!("{id}: {e}"));
        }
        out.installed.push(id.clone());
    }

    if cfg.cleanup {
        let ours: Vec<String> = profiles.iter().map(|(id, _)| id.clone()).collect();
        if let Ok(all) = client.copy_all().await {
            for p in all {
                if let Some((appid, uuid)) = profile_info(&p)
                    && ours.contains(&appid)
                    && !new_uuids.contains(&uuid)
                    && client.remove(&uuid).await.is_ok()
                {
                    out.removed += 1;
                }
            }
        }
    }
    out
}

fn runtime() -> &'static tokio::runtime::Runtime {
    static RT: once_cell::sync::OnceCell<tokio::runtime::Runtime> = once_cell::sync::OnceCell::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .expect("tokio runtime")
    })
}

fn to_c(s: String) -> *mut c_char {
    CString::new(s).unwrap_or_default().into_raw()
}

/// Starts the WireGuard loopback reflector (idempotent) and returns
/// {"ok":true,"config":"<WireGuard tunnel to import>","running":bool}.
/// `config_json` needs only {"data_dir": "..."}.
///
/// # Safety
/// `config_json` must be a valid NUL-terminated string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mr_wg_start(config_json: *const c_char) -> *mut c_char {
    let raw = if config_json.is_null() { String::new() } else { unsafe { CStr::from_ptr(config_json) }.to_string_lossy().into_owned() };
    let dir = serde_json::from_str::<serde_json::Value>(&raw)
        .ok()
        .and_then(|v| v.get("data_dir").and_then(|d| d.as_str()).map(PathBuf::from));
    let Some(dir) = dir else {
        return to_c(serde_json::json!({"ok": false, "error": "data_dir missing"}).to_string());
    };
    match wg::start(&dir) {
        Ok(conf) => to_c(serde_json::json!({"ok": true, "config": conf, "running": wg::running()}).to_string()),
        Err(e) => to_c(serde_json::json!({"ok": false, "error": e}).to_string()),
    }
}

/// Runs a full refresh. Blocking: call it from a background thread.
/// `config_json` is the `Config` above. Returns the outcome as JSON.
///
/// # Safety
/// `config_json` must be a valid NUL-terminated string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mr_refresh(
    config_json: *const c_char,
    code_cb: Option<CodeCallback>,
    ctx: *mut c_void,
) -> *mut c_char {
    init();
    if config_json.is_null() {
        return to_c(serde_json::to_string(&Outcome::fail("config", "null config")).unwrap());
    }
    let raw = unsafe { CStr::from_ptr(config_json) }.to_string_lossy().into_owned();
    let cfg: Config = match serde_json::from_str(&raw) {
        Ok(c) => c,
        Err(e) => return to_c(serde_json::to_string(&Outcome::fail("config", e)).unwrap()),
    };
    let cb = Cb {
        f: code_cb,
        ctx: ctx as usize,
    };
    let out = runtime().block_on(refresh(cfg, cb));
    to_c(serde_json::to_string(&out).unwrap_or_else(|_| "{\"ok\":false}".into()))
}

/// Checks only the device side (VPN + pairing file), no Apple ID.
/// Returns `{"ok":true}` or `{"ok":false,"stage":"device","error":...}`.
///
/// # Safety
/// `config_json` must be a valid NUL-terminated string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mr_check_device(config_json: *const c_char) -> *mut c_char {
    init();
    if config_json.is_null() {
        return to_c(serde_json::to_string(&Outcome::fail("config", "null config")).unwrap());
    }
    let raw = unsafe { CStr::from_ptr(config_json) }.to_string_lossy().into_owned();
    let cfg: Config = match serde_json::from_str(&raw) {
        Ok(c) => c,
        Err(e) => return to_c(serde_json::to_string(&Outcome::fail("config", e)).unwrap()),
    };
    let out = runtime().block_on(async {
        let mut conn = match connect(&cfg).await {
            Ok(c) => c,
            Err(e) => return Outcome::fail("device", e),
        };
        match conn.misagent().await {
            Ok(mut c) => match c.copy_all().await {
                Ok(p) => Outcome {
                    ok: true,
                    installed: vec![format!("{} profiles on device", p.len())],
                    ..Default::default()
                },
                Err(e) => Outcome::fail("device", e),
            },
            Err(e) => Outcome::fail("device", e),
        }
    });
    to_c(serde_json::to_string(&out).unwrap_or_default())
}

/// Signs a new Muse .ipa on the phone (with the certificate key the Muse Installer handed
/// over) and installs it over the running app. iOS closes Muse while it installs.
async fn update(cfg: Config, cb: Cb) -> Outcome {
    use base64::Engine;
    use isideload::sideload::SideloaderBuilder;
    use isideload::sideload::builder::{ExtensionsBehavior, ExtensionsBehaviorSelection, MaxCertsBehavior};
    use isideload::util::callbacks::{ExtensionsBehaviorCallbackBox, MaxCertsCallbackBox};
    use isideload::util::storage::SideloadingStorage;

    let Some(signing) = cfg.signing.as_ref() else {
        return Outcome::fail("signing", "No signing key. Run the Muse Installer on the PC once more.");
    };
    let Some(ipa) = cfg.ipa_path.as_ref() else {
        return Outcome::fail("config", "no ipa_path");
    };
    let key = match base64::engine::general_purpose::STANDARD.decode(signing.private_key.trim()) {
        Ok(k) => k,
        Err(e) => return Outcome::fail("signing", e),
    };
    // isideload keeps the key under sha256(lowercased Apple ID)/key, like on the PC
    let email = signing.email.clone().unwrap_or_else(|| cfg.email.clone()).to_lowercase();
    let storage = FsStorage::new(PathBuf::from(&cfg.data_dir).join("sign"));
    let hash: String = {
        use sha2::Digest;
        sha2::Sha256::digest(email.as_bytes()).iter().map(|b| format!("{b:02x}")).collect()
    };
    if let Err(e) = storage.store_data(&format!("{hash}/key"), &key) {
        return Outcome::fail("signing", e);
    }

    let mut account = match login(&cfg, cb).await {
        Ok(a) => a,
        Err(e) => return Outcome::fail("login", e),
    };
    let session = match DeveloperSession::from_account(&mut account).await {
        Ok(s) => s,
        Err(e) => return Outcome::fail("login", e),
    };
    let mut sideloader = SideloaderBuilder::<MaxCertsCallbackBox, ExtensionsBehaviorCallbackBox>::new(session, email)
        .machine_name(signing.machine_name.clone())
        .storage(Box::new(storage))
        .extensions_behavior(ExtensionsBehaviorSelection::Fixed(ExtensionsBehavior::ReuseMain))
        // never revoke anything from the phone
        .max_certs_behavior(MaxCertsBehavior::Error)
        .build();
    let signed = match sideloader
        .sign_app(
            PathBuf::from(ipa),
            None,
            false,
            None::<fn(f32) -> std::future::Ready<()>>,
            None,
            None,
        )
        .await
    {
        Ok((path, _)) => path,
        Err(e) => return Outcome::fail("sign", e),
    };

    let mut conn = match connect(&cfg).await {
        Ok(c) => c,
        Err(e) => return Outcome::fail("device", e),
    };
    if let Err(e) = conn.install_app(&signed).await {
        return Outcome::fail("install", e);
    }
    let _ = std::fs::remove_dir_all(&signed);
    Outcome {
        ok: true,
        installed: vec![cfg.bundle_id.clone()],
        ..Default::default()
    }
}

/// Signs and installs the .ipa at `ipa_path` (blocking). Same JSON in/out as `mr_refresh`;
/// needs `signing` in the config. On success iOS may close Muse before this returns.
///
/// # Safety
/// `config_json` must be a valid NUL-terminated string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mr_update(
    config_json: *const c_char,
    code_cb: Option<CodeCallback>,
    ctx: *mut c_void,
) -> *mut c_char {
    init();
    if config_json.is_null() {
        return to_c(serde_json::to_string(&Outcome::fail("config", "null config")).unwrap());
    }
    let raw = unsafe { CStr::from_ptr(config_json) }.to_string_lossy().into_owned();
    let cfg: Config = match serde_json::from_str(&raw) {
        Ok(c) => c,
        Err(e) => return to_c(serde_json::to_string(&Outcome::fail("config", e)).unwrap()),
    };
    let cb = Cb { f: code_cb, ctx: ctx as usize };
    let out = runtime().block_on(update(cfg, cb));
    to_c(serde_json::to_string(&out).unwrap_or_else(|_| "{\"ok\":false}".into()))
}

/// Frees a string returned by this library.
///
/// # Safety
/// `s` must come from `mr_refresh` / `mr_check_device`, or be NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mr_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}
