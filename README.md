<div align="center">

<img src=".github/assets/icon.png" alt="MysteryLight Icon" width="160">

# MysteryLight

Unofficial third-party iOS client for the [Mysterium Dark](https://play.google.com/store/apps/details?id=network.mysterium.vpn) VPN, running the Mysterium node on device over WireGuard.

</div>

## App Screenshots

<p align="center">
  <img src=".github/assets/screenshots/onboarding.png" alt="MysteryLight welcome screen" width="24%">
  <img src=".github/assets/screenshots/home.png" alt="MysteryLight home screen while connected" width="24%">
  <img src=".github/assets/screenshots/account.png" alt="MysteryLight account tab with wallet and identity" width="24%">
  <img src=".github/assets/screenshots/settings.png" alt="MysteryLight settings tab" width="24%">
</p>

## What It Does

- Connects to Mysterium nodes from iPhone through a Packet Tunnel extension
- Creates identities or imports them from a keystore file, private key or QR code from another phone, and switches between them
- Search nodes by country, city, ISP or node ID, filter by IP type and price, and sort by price, quality or node count
- Shows your original and new IP, with an option to blur them
- Kill switch, connect on demand, custom DNS and price limits
- SOCKS5 and HTTP proxy at `172.20.10.1:1080` for devices on your Personal Hotspot, since iOS does not send hotspot traffic through a VPN
- Wallet with balance, session history and top up by PayPal, card, crypto or MYST
- Console with app and tunnel logs that can be exported

> [!NOTE]
> MysteryLight is an unofficial client and is not affiliated with, endorsed by or supported by Mysterium Dark, Mysterium Network or their team.
>
> It is a personal project and is not published on the App Store. It was built with heavy AI assistance and is tested on my own devices, so expect bugs.

## Download

- Unsigned .ipa: [GitHub Releases](https://github.com/tfourj/MysteryLight/releases/latest)
- Builds of the latest commit: [GitHub Actions](https://github.com/tfourj/MysteryLight/actions)
- AltStore or SideStore source: `https://raw.githubusercontent.com/tfourj/MysteryLight/refs/heads/main/altstore.json`

Requires iOS 18 or later. Sign it with a paid Apple developer account. Free accounts cannot sign the Network Extension entitlement the VPN needs, so the app installs but cannot connect. If a signing tool drops or changes an entitlement, Home shows what is missing.

## Building

Requirements: Xcode, Go and an Apple developer account with the Network Extension capability.

1. Build the Mysterium core framework:

   ```bash
   ./scripts/build-core.sh
   ```

   This fetches the pinned Mysterium node source, applies `core/patches` and builds `Frameworks/MysteriumCore.xcframework`.

2. Open `MysteryLight.xcodeproj`, set your team and bundle IDs for the app and the `MysteryLightTunnel` extension, and update the App Group and keychain group in `Config/` to match.

3. Build and run on a device.

To build an unsigned .ipa into `build/`, run `./scripts/build-ipa.sh`.

## Credits & Acknowledgments

- [`mysteriumnetwork/node`](https://github.com/mysteriumnetwork/node)
- [`wireguard-go`](https://git.zx2c4.com/wireguard-go)
- [`gomobile`](https://github.com/golang/mobile)

## License

This project is licensed under the GPLv3 - see the [License](LICENSE) file for details.
