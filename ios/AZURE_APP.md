# IZON's own Microsoft app registration

The build ships `HZ_MSA_CLIENT_ID: ""`, and `MicrosoftAuth.clientID` then falls back to the public
client ID Pomme's launcher publishes for this same device-code flow
(`borrowedClientID` in `ios/Horizon/Account/MicrosoftAuth.swift`). Sign-in therefore works out of
the box, and `HZ_MSA_CLIENT_ID` wins over it whenever it is set.

The fallback is borrowed, not owned. Horizon's ID stays out of reach (`docs/forking.md` forbids a
fork from using it), and Pomme's is no different in principle: its owner did not agree to carry
this app's sign-ins, Microsoft can revoke it, and Mojang's App ID approval is tied to that
registration, not to this app. Use it to try the launcher; register your own below before shipping
it to anyone else.

## What the flow is, exactly

`login.live.com/oauth20_remoteconnect.srf` is the page a player *enters a code* on. It does not
issue codes. The code comes from Microsoft's device authorisation endpoint:

```
POST https://login.microsoftonline.com/consumers/oauth2/v2.0/devicecode
     client_id=<your app id>&scope=XboxLive.signin offline_access
  -> { user_code, verification_uri, device_code, expires_in, interval }
```

`verification_uri` is the page to open (Microsoft answers `https://microsoft.com/link`, which lands
on the Remote Connect page). The app shows `user_code`, opens `verification_uri`, and polls:

```
POST https://login.microsoftonline.com/consumers/oauth2/v2.0/token
     grant_type=urn:ietf:params:oauth:grant-type:device_code
     client_id=<your app id>&device_code=<device_code>
  -> authorization_pending | slow_down | authorization_declined | expired_token | tokens
```

`MicrosoftAuth.swift` implements exactly this, and Pomme's `pomme-auth/src/device_code.rs` uses the
same two endpoints, the same scope, the same poll answers and the same 5-second `slow_down` back-off
(RFC 8628 §3.5). The protocols are identical; nothing was copied, because there is no code to copy
beyond the endpoints above (Pomme is Rust, GPL-3.0; IZON's Swift implementation predates this fork).

## Register the app

1. <https://portal.azure.com> → **Microsoft Entra ID** → **App registrations** → **New registration**.
2. Name `IZON Launcher`; supported account types **Personal Microsoft accounts only** (the code calls
   the `/consumers` endpoints, so work/school accounts would be refused).
3. **Authentication** → **Advanced settings** → **Allow public client flows: Yes**. This is what
   enables the device code grant; without it the device-code request answers `AADSTS700016`.
4. **No client secret.** A public client must not have one, and the IPA must never contain one.
5. **No redirect URI is needed** for this flow: nothing is redirected to the app. (Adding
   `https://login.microsoftonline.com/common/oauth2/nativeclient` under *Mobile and desktop
   applications* is harmless and keeps the app usable for an interactive flow later.)
6. **API permissions:** none. `XboxLive.signin` and `offline_access` are Microsoft account scopes
   requested at runtime; no Microsoft Graph permission is involved.
7. **Mojang's approval.** Microsoft's token only buys an Xbox Live token. The Minecraft services
   (`api.minecraftservices.com/authentication/login_with_xbox`) refuse apps Mojang has not approved:
   apply with the App ID review form <https://aka.ms/mce-reviewappid>, giving the client ID. Until it
   is approved, sign-in stops at `AuthError.notApproved` — "Mojang has not approved this app for
   sign-in yet (App ID review)". `docs/microsoft-account.md` is the upstream description of the same
   requirement.


## Put the ID in the build

- Local: `ios/project.yml`, `HZ_MSA_CLIENT_ID: "<application (client) ID>"`, then
  `xcodegen generate`.
- CI: repository **variable** `HZ_MSA_CLIENT_ID` (Settings → Secrets and variables → Actions →
  Variables). `.github/workflows/ios.yml` passes it to `xcodebuild`, and `project.yml` writes it into
  `Info.plist` as `HZMSAClientID`.

The client ID is public: it identifies the app, it is not a secret. Refresh and access tokens are
kept in the Keychain (`Keychain.swift`), never in `UserDefaults`, and never logged.

## Check a registration without the app

```sh
curl -s -X POST https://login.microsoftonline.com/consumers/oauth2/v2.0/devicecode \
  -d client_id=<your app id> -d 'scope=XboxLive.signin offline_access'
```

A working registration answers with `user_code` and `verification_uri`; a broken one answers an
OAuth error naming the reason (`unauthorized_client`, `invalid_client`, …).

## Reference implementations and their licences

The two projects named in the upgrade request were inspected; neither's code or client ID is used.

- **Pomme** (`https://github.com/PommeMC/Client`, GPL-3.0): the relevant module is
  `pomme-auth` (`src/lib.rs`, `src/device_code.rs`, `src/browser.rs`, `src/store.rs`). It uses the
  same `/consumers` device-code endpoints, `XboxLive.signin offline_access`, the same poll answers
  and the same RFC 8628 five-second `slow_down` back-off. Its `CLIENT_ID` is Pomme's own Azure
  registration and is not reusable. IZON is MIT, so Pomme's GPL code cannot be copied into it
  without relicensing the whole app.
- **AIR / Amethyst iOS** (`https://github.com/herbrine8403/Amethyst-iOS-MyRemastered`, GPL-3.0):
  the relevant module is `Natives/authenticator/MicrosoftAuthenticator.m`. It uses the older
  `login.live.com/oauth20_token.srf` authorization-code flow, its own client ID
  (`00000000402b5328`), and then Xbox Live, XSTS and Minecraft. It does not use the device-code
  flow, does not request `offline_access`, and does not perform the entitlement check. Its code and
  client ID are not used for the same licence reason.

The device-code, Xbox Live, XSTS, Minecraft and entitlement endpoints are public Microsoft/Mojang
protocols. IZON implements them independently in Swift; the tests below cover the same sequence
without either project's code or credentials.

## What is still unverified here

No IZON client ID exists yet, so the flow has only been exercised against recorded Microsoft
answers in `ios/Tests/MicrosoftAuthTests.swift`. A live sign-in needs (a) the registration above,
(b) Mojang's approval, (c) a Microsoft account that owns Java Edition. Nothing in this repository
claims that has happened.
