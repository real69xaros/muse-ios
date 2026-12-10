//! Loopback reflector for the free WireGuard app, so Muse can reach this iPhone's own
//! lockdown / RemotePairing services without LocalDevVPN.
//!
//! iOS only lets a service like lockdownd accept connections that seem to come from
//! another host. The WireGuard app (App Store, free, already has the VPN entitlement
//! that a free Apple ID cannot get) routes 10.7.0.1/32 into a tunnel whose "server" is
//! this module, listening on 127.0.0.1:51820 inside Muse. Every IPv4 packet that comes
//! out of the tunnel is sent straight back in with source and destination swapped:
//! a SYN from 10.7.0.10 (the tunnel address) to 10.7.0.1:62078 returns to the phone as
//! a SYN from 10.7.0.1 to 10.7.0.10:62078, which lockdownd accepts; its reply goes the
//! same way back. Swapping the two addresses changes neither the IPv4 header checksum
//! nor the TCP/UDP pseudo-header checksum (both are sums), so nothing is recomputed.
//!
//! The WireGuard protocol itself is Cloudflare's boringtun (BSD-3-Clause). Keys are
//! generated per iPhone on first use and kept in `<data_dir>/wg/keys`.

use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as B64;
use boringtun::noise::{Tunn, TunnResult};
use boringtun::x25519::{PublicKey, StaticSecret};
use rand_core::{OsRng, RngCore};

pub const LISTEN: &str = "127.0.0.1:51820";
/// The address Muse connects to (same as with LocalDevVPN).
pub const DEVICE_IP: Ipv4Addr = Ipv4Addr::new(10, 7, 0, 1);
/// The phone's own address inside the WireGuard tunnel.
pub const TUNNEL_IP: Ipv4Addr = Ipv4Addr::new(10, 7, 0, 10);

static STARTED: AtomicBool = AtomicBool::new(false);
static RUNNING: AtomicBool = AtomicBool::new(false);

pub struct Keys {
    server: StaticSecret,
    client: StaticSecret,
}

fn random_secret() -> StaticSecret {
    let mut b = [0u8; 32];
    OsRng.fill_bytes(&mut b);
    StaticSecret::from(b)
}

fn keys_path(data_dir: &Path) -> PathBuf {
    data_dir.join("wg").join("keys")
}

/// This iPhone's key pair (created once).
pub fn keys(data_dir: &Path) -> Result<Keys, String> {
    let p = keys_path(data_dir);
    if let Ok(s) = std::fs::read_to_string(&p) {
        let mut it = s.lines().filter_map(|l| B64.decode(l.trim()).ok()).filter_map(|v| <[u8; 32]>::try_from(v).ok());
        if let (Some(a), Some(b)) = (it.next(), it.next()) {
            return Ok(Keys { server: StaticSecret::from(a), client: StaticSecret::from(b) });
        }
    }
    let k = Keys { server: random_secret(), client: random_secret() };
    std::fs::create_dir_all(p.parent().unwrap()).map_err(|e| e.to_string())?;
    let body = format!("{}\n{}\n", B64.encode(k.server.to_bytes()), B64.encode(k.client.to_bytes()));
    std::fs::write(&p, body).map_err(|e| e.to_string())?;
    Ok(k)
}

/// The tunnel to import into the WireGuard app. Only 10.7.0.1 goes through it, so the
/// rest of the internet (and DNS) is untouched and it can stay on all the time.
pub fn client_config(k: &Keys) -> String {
    format!(
        "[Interface]\nPrivateKey = {}\nAddress = {}/32\n\n[Peer]\nPublicKey = {}\nAllowedIPs = {}/32\nEndpoint = {}\nPersistentKeepalive = 25\n",
        B64.encode(k.client.to_bytes()),
        TUNNEL_IP,
        B64.encode(PublicKey::from(&k.server).as_bytes()),
        DEVICE_IP,
        LISTEN,
    )
}

/// Starts the reflector on a background thread (once per process). It rebinds by
/// itself when iOS takes the socket away while Muse is suspended.
pub fn start(data_dir: &Path) -> Result<String, String> {
    let k = keys(data_dir)?;
    let conf = client_config(&k);
    if !STARTED.swap(true, Ordering::SeqCst) {
        let server = k.server.clone();
        let client = PublicKey::from(&k.client);
        std::thread::Builder::new()
            .name("muse-wg".into())
            .spawn(move || loop {
                if let Ok(sock) = UdpSocket::bind(LISTEN) {
                    RUNNING.store(true, Ordering::SeqCst);
                    serve(&sock, server.clone(), client);
                    RUNNING.store(false, Ordering::SeqCst);
                }
                std::thread::sleep(Duration::from_secs(1));
            })
            .map_err(|e| e.to_string())?;
    }
    Ok(conf)
}

pub fn running() -> bool {
    RUNNING.load(Ordering::SeqCst)
}

/// Swaps the IPv4 source and destination of a packet in place. False if it is not IPv4.
pub fn reflect(pkt: &mut [u8]) -> bool {
    if pkt.len() < 20 || pkt[0] >> 4 != 4 {
        return false;
    }
    let mut src = [0u8; 4];
    src.copy_from_slice(&pkt[12..16]);
    pkt.copy_within(16..20, 12);
    pkt[16..20].copy_from_slice(&src);
    true
}

/// One socket's lifetime. Returns on a socket error so the caller rebinds.
fn serve(sock: &UdpSocket, server: StaticSecret, client: PublicKey) {
    let _ = sock.set_read_timeout(Some(Duration::from_millis(250)));
    let mut tunn = Tunn::new(server, client, None, None, 0, None);
    let mut inbuf = vec![0u8; 65536];
    let mut out = vec![0u8; 65536 + 64];
    let mut out2 = vec![0u8; 65536 + 64];
    let mut peer: Option<SocketAddr> = None;

    loop {
        let (n, from) = match sock.recv_from(&mut inbuf) {
            Ok(v) => v,
            Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {
                // handshake retries / keepalives
                if let (Some(p), TunnResult::WriteToNetwork(b)) = (peer, tunn.update_timers(&mut out)) {
                    let _ = sock.send_to(b, p);
                }
                continue;
            }
            Err(_) => return,
        };
        peer = Some(from);

        match tunn.decapsulate(Some(from.ip()), &inbuf[..n], &mut out) {
            TunnResult::WriteToNetwork(b) => {
                // handshake response; then flush anything boringtun queued
                let _ = sock.send_to(b, from);
                while let TunnResult::WriteToNetwork(b) = tunn.decapsulate(None, &[], &mut out) {
                    let _ = sock.send_to(b, from);
                }
            }
            TunnResult::WriteToTunnelV4(p, _) => {
                let mut pkt = p.to_vec();
                if reflect(&mut pkt) {
                    if let TunnResult::WriteToNetwork(b) = tunn.encapsulate(&pkt, &mut out2) {
                        let _ = sock.send_to(b, from);
                    }
                }
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn swaps_ipv4_addresses_and_keeps_checksum() {
        // 20-byte IPv4 header 10.7.0.10 -> 10.7.0.1 with a valid checksum
        let mut h = [0x45u8, 0, 0, 20, 0, 0, 0x40, 0, 64, 6, 0, 0, 10, 7, 0, 10, 10, 7, 0, 1];
        let sum = |h: &[u8]| -> u16 {
            let mut s: u32 = h.chunks(2).map(|c| u16::from_be_bytes([c[0], c[1]]) as u32).sum();
            while s >> 16 != 0 { s = (s & 0xffff) + (s >> 16); }
            !(s as u16)
        };
        let c = sum(&h);
        h[10..12].copy_from_slice(&c.to_be_bytes());
        assert!(reflect(&mut h));
        assert_eq!(&h[12..16], &[10, 7, 0, 1]);
        assert_eq!(&h[16..20], &[10, 7, 0, 10]);
        assert_eq!(sum(&h), 0, "checksum still valid after the swap");
        assert!(!reflect(&mut [0x60u8; 40]), "IPv6 is left alone");
    }

    #[test]
    fn handshake_and_reflect_through_a_real_wireguard_peer() {
        let dir = std::env::temp_dir().join(format!("muse-wg-test-{}", std::process::id()));
        let k = keys(&dir).unwrap();
        // same keys on the second call
        let k2 = keys(&dir).unwrap();
        assert_eq!(k.server.to_bytes(), k2.server.to_bytes());
        let conf = client_config(&k);
        assert!(conf.contains("AllowedIPs = 10.7.0.1/32") && conf.contains("Endpoint = 127.0.0.1:51820"));

        // our side on a free port
        let server_sock = UdpSocket::bind("127.0.0.1:0").unwrap();
        let addr = server_sock.local_addr().unwrap();
        let (sk, cp) = (k.server.clone(), PublicKey::from(&k.client));
        std::thread::spawn(move || serve(&server_sock, sk, cp));

        // the "WireGuard app"
        let cli = UdpSocket::bind("127.0.0.1:0").unwrap();
        cli.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
        let mut wg = Tunn::new(k.client.clone(), PublicKey::from(&k.server), None, None, 1, None);
        let mut buf = vec![0u8; 2048];
        let mut rx = vec![0u8; 2048];

        // a tiny IPv4 packet from the phone's tunnel address to 10.7.0.1
        let pkt = [0x45u8, 0, 0, 20, 0, 0, 0x40, 0, 64, 17, 0, 0, 10, 7, 0, 10, 10, 7, 0, 1];
        // first encapsulate starts the handshake and queues the packet
        if let TunnResult::WriteToNetwork(b) = wg.encapsulate(&pkt, &mut buf) {
            cli.send_to(b, addr).unwrap();
        }
        let mut got = None;
        for _ in 0..10 {
            let Ok((n, _)) = cli.recv_from(&mut rx) else { break };
            match wg.decapsulate(Some(IpAddr::V4(Ipv4Addr::LOCALHOST)), &rx[..n], &mut buf) {
                TunnResult::WriteToNetwork(b) => {
                    cli.send_to(b, addr).unwrap();
                    while let TunnResult::WriteToNetwork(b) = wg.decapsulate(None, &[], &mut buf) {
                        cli.send_to(b, addr).unwrap();
                    }
                }
                TunnResult::WriteToTunnelV4(p, _) => {
                    got = Some(p.to_vec());
                    break;
                }
                _ => {}
            }
        }
        let got = got.expect("reflected packet came back through the tunnel");
        assert_eq!(&got[12..16], &[10, 7, 0, 1], "source is now 10.7.0.1");
        assert_eq!(&got[16..20], &[10, 7, 0, 10], "destination is the phone");
        let _ = std::fs::remove_dir_all(dir);
    }
}
