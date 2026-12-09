# MuseRefresh

Keeps Muse for iPhone signed on a **free Apple ID without a PC**.

A free Apple ID gives 7-day provisioning profiles, but the development certificate that
signed the app lasts much longer. So the phone only needs a new profile every week:

1. sign in to the Apple ID (anisette: iloader's servers, then SideStore's; the state is
   kept in `Application Support/MuseRefresh`, so 2FA is rare),
2. download a fresh team provisioning profile for Muse's app ID,
3. install it on the same iPhone through `misagent`, reached over **LocalDevVPN**
   (loopback VPN, `10.7.0.1`) with the pairing file: RPPairing on iOS 26.4+/27,
   classic lockdown before that.

Nothing is re-signed or reinstalled, so music keeps playing during a refresh.

Built on [isideload](https://github.com/nab138/isideload) and
[idevice](https://github.com/jkcoxson/idevice) (both MIT). CI builds
`libmuserefresh.a` for `aarch64-apple-ios`; Swift calls it through
`include/muserefresh.h` (see `Muse/Sources/AutoRefresh.swift`).

Triggers: opening Muse, iOS background refresh, and the **Refresh Muse** Shortcuts
action (a daily Personal Automation: "Connect VPN (LocalDevVPN)" then "Refresh Muse").
The pairing file comes from the Muse Installer (PC), which puts `MusePairing.plist` in
Muse's Documents; it can also be imported in Settings → Auto-refresh.
