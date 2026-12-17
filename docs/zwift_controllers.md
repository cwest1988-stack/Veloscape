# Zwift Click / Click v2 / Play / Ride over Bluetooth LE: protocol notes for a Python + bleak client

Research date: 19 Nov 2026. Read-only web research; nothing here was tested on hardware by me.
Everything is taken from published open-source code and reverse-engineering write-ups. Protocol facts
(UUIDs, byte values, field numbers) are reported; no source code is copied. The decodes of example byte
strings were re-done by me with a throwaway varint decoder and are marked "(my decode)".

Legend: **[agreed]** = two or more independent sources say the same; **[single]** = one source only;
**[unconfirmed]** = could not be confirmed, or sources disagree (see section 13).

---

## 1. Short answer per device

| Device | Advertised type byte (company 0x094A) | Transport encryption | Handshake you write to `...0003` | Button frame |
|---|---|---|---|---|
| Zwift Click v1 (one unit, + / -) | `0x09` | Optional. Plain mode if you send bare `RideOn`; ECDH/AES-CCM mode if you send `RideOn` + 2 bytes + 64-byte key | `52 69 64 65 4F 6E` | type `0x37`, protobuf fields 1 (+) and 2 (-), **0 = pressed** |
| Zwift Click v2 (two pods) | right `0x0A`, left `0x0B` | None (plain frames). But the LEFT pod's own buttons need a server-signed "unlock" that lasts about 24 h | `52 69 64 65 4F 6E 02 03`, then `00 08 00`, then `00 08 10` (100 ms apart) | type `0x23`, field 1 = 32-bit bitmap, **a cleared bit (0) = pressed** |
| Zwift Play fw 1.x (left + right, two connections) | right `0x02`, left `0x03` | Optional, same as Click v1 | `52 69 64 65 4F 6E` | type `0x07`, fields 1-9, **0 = pressed**, field 8 = analogue paddle (sint32, -100..100) |
| Zwift Play fw 2.0.1 (one connection for both) | `0x0E` | None known (uses the Ride protocol) [single] | `52 69 64 65 4F 6E` [single] | type `0x23` like the Ride [single] |
| Zwift Ride (connect to LEFT only) | left `0x08`, right `0x07` | None | `52 69 64 65 4F 6E` | type `0x23`, field 1 bitmap (a cleared bit = pressed) + analogue paddles |

All of them use the same three characteristics (section 3). No source needed OS-level pairing/bonding.
No third-party package is needed for the plain mode (a 15-line varint parser is enough).

---

## 2. Recognising the devices in a scan

### 2.1 Manufacturer data
- Company id `0x094A` (decimal 2378, Zwift Inc). Payload after the company id: byte 0 = device type, bytes 1-2 = last two
  bytes of the BLE address (5 bytes in total counting the company id). **[agreed]**
  Sources: https://www.makinolo.com/blog/2023/10/08/connecting-to-zwift-play-controllers/ ,
  https://github.com/ajchellew/zwiftplay/blob/main/zaplibrary/src/main/java/com/che/zap/device/common/ZapConstants.kt ,
  https://github.com/OpenBikeControl/bikecontrol/blob/main/lib/bluetooth/devices/zwift/constants.dart
- In bleak: `advertisement_data.manufacturer_data.get(0x094A)` gives the payload bytes; `payload[0]` is the type.

| Type byte | Device | Source |
|---|---|---|
| `0x01` | Zwift Hub trainer | https://www.makinolo.com/blog/2024/07/26/zwift-ride-protocol/ |
| `0x02` | Play, RIGHT | Makinolo (Play post), ajchellew ZapConstants.kt, BikeControl constants.dart (URLs above) **[agreed]** |
| `0x03` | Play, LEFT | same three **[agreed]** |
| `0x07` | Ride, RIGHT (do not connect) | Makinolo Ride post; BikeControl constants.dart **[agreed]**. qdomyos-zwift treats 7 as "left": see section 13 |
| `0x08` | Ride, LEFT (connect to this one) | Makinolo Ride post; BikeControl constants.dart **[agreed]** |
| `0x09` | Click v1 ("BC1") | Makinolo; ajchellew; BikeControl **[agreed]** |
| `0x0A` | Click v2, RIGHT pod | BikeControl constants.dart (code comment still says "unconfirmed"); https://github.com/thomaschampagne/zwiftboard/blob/dev/internal/zwift/protocol.go (hardware-tested) **[agreed]** |
| `0x0B` | Click v2, LEFT pod | same two **[agreed]**. qdomyos-zwift calls 11 "v1": see section 13 |
| `0x0E` | Play on firmware 2.x (`RC1_FW2`) | BikeControl constants.dart **[single]** |

### 2.2 Local names
- Click v1 and both Click v2 pods advertise as `Zwift Click`. Sources: https://github.com/thezenox/click2keyboard (scan by name),
  https://github.com/cmdl-dev/Zwift-Click-V2-Universal-PC-Controller/blob/HEAD/bikebridge/devices/zwift_click_v2.py ,
  https://github.com/OpenBikeControl/bikecontrol/blob/main/lib/bluetooth/emulation/profiles/zwift_profiles.dart (test fixtures named the same). **[agreed]**
- Play: `Zwift Play` (both sides). Source: Makinolo Play post. **[agreed with BikeControl]**
- Ride: `Zwift SF2` per Makinolo (July 2024, https://www.makinolo.com/blog/2024/07/26/zwift-ride-protocol/); `Zwift Ride` per BikeControl
  (https://github.com/OpenBikeControl/bikecontrol/blob/main/lib/bluetooth/devices/bluetooth_device.dart). qdomyos-zwift accepts
  `ZWIFT PLAY`, `ZWIFT RIDE` and `ZWIFT SF2` (https://github.com/cagnulein/qdomyos-zwift/blob/master/src/devices/bluetooth.cpp).
  Treat both names as possible. **[unconfirmed which firmware uses which]**
- The name is not always in the same advertisement as the manufacturer data; zwiftboard falls back to "name starts with zwift"
  when there is no manufacturer record, BikeControl does the reverse (https://github.com/thomaschampagne/zwiftboard/blob/dev/internal/zwift/protocol.go).
  Recommendation: accept company id 0x094A OR name prefix `Zwift`.

### 2.3 Advertised service UUIDs
- `00000001-19ca-4651-86e5-fa29dcdd09d1` in the 128-bit service list (Play, Click v1). Source: Makinolo Play post; ajchellew scan filter
  (https://github.com/ajchellew/zwiftplay/blob/main/app/src/main/java/com/che/zwiftplayhost/ble/BleControllerScanner.kt). **[agreed]**
- `0000fc82-0000-1000-8000-00805f9b34fb` (16-bit `FC82`) on the Ride since a January 2025 firmware update (Makinolo Ride post, edit of Jan 2025)
  and on the Click v2 (https://github.com/MaximumTrainer/MaximumTrainer_Redux/pull/307). BikeControl scans for all three:
  the 128-bit UUID, short `0001`, and `fc82` (bluetooth_device.dart, URL above). **[agreed]**

---

## 3. GATT layout

Zwift service ("ZAP" = Zwift Accessory Protocol; Zwift calls the Play "RC1" and the Click "BC1"):

| Item | UUID | Properties | Use |
|---|---|---|---|
| Service (older) | `00000001-19ca-4651-86e5-fa29dcdd09d1` | | Play, Click v1, older Ride firmware |
| Service (newer) | `0000fc82-0000-1000-8000-00805f9b34fb` | | Ride (fw from Jan 2025), Click v2 |
| ASYNC | `00000002-19ca-4651-86e5-fa29dcdd09d1` | Notify | button frames, idle, battery, vendor frames |
| SYNC_RX | `00000003-19ca-4651-86e5-fa29dcdd09d1` | Write, Write-without-response | everything you send |
| SYNC_TX | `00000004-19ca-4651-86e5-fa29dcdd09d1` | Indicate, Read | handshake reply, command responses |
| (unknown) | `00000006-19ca-4651-86e5-fa29dcdd09d1` | Indicate, Read, Write, Write-NR | never seen used (Play) |
| (debug) | `00000005-19ca-4651-86e5-fa29dcdd09d1` | | in Companion app code, not on real hardware |
| (Click v2 only) | `00000100-19ca-4651-86e5-fa29dcdd09d1`, `00000101-19ca-4651-86e5-fa29dcdd09d1` | write | appear only in BikeControl's emulator fixtures labelled as Click v2 unlock characteristics **[unconfirmed on real hardware]** |

- The characteristic UUIDs are the same under either service; BikeControl looks for the FC82 service first, then the 128-bit one, and takes
  the three characteristics by UUID. Sources: https://github.com/ajchellew/zwiftplay/blob/main/README.md (properties list),
  https://github.com/ajchellew/zwiftplay/blob/main/zaplibrary/src/main/java/com/che/zap/device/common/ZapBleUuids.kt ,
  https://github.com/OpenBikeControl/bikecontrol/blob/main/lib/bluetooth/devices/zwift/zwift_device.dart ,
  https://github.com/OpenBikeControl/bikecontrol/blob/main/lib/bluetooth/emulation/profiles/zwift_profiles.dart . **[agreed]**
- With bleak you can address characteristics by UUID without naming the service, so the service change does not matter.
- Standard services also present: Device Information `0x180A` (manufacturer `2A29` "Zwift Inc.", serial `2A25`, hardware rev `2A27`
  e.g. "B.0", firmware rev `2A26` e.g. "1.1.0"), Battery `0x180F` / level `2A19` (notify). Source: ZapBleUuids.kt (URL above),
  https://github.com/ajchellew/zwiftplay/blob/main/app/src/main/java/com/che/zwiftplayhost/ble/ZwiftAccessoryBleManager.kt . **[agreed]**
- Battery also arrives as a ZAP frame: type `0x19`, protobuf field 2 = percent, e.g. `19 10 50` = 80 % (my decode).
  Sources: https://github.com/ajchellew/zwiftplay/blob/main/zaplibrary/src/main/java/com/che/zap/proto/BatteryStatus.kt ,
  https://github.com/thomaschampagne/zwiftboard/blob/dev/AGENTS.md (logged `19 10 50`), BikeControl zwift_device.dart (reads the byte after `10`). **[agreed]**
- A second advertiser at address + 1 with the Nordic DFU service `0xFE59` can show up (firmware update mode). Source: ajchellew README. **[single]**

---

## 4. Handshake, plain (unencrypted) mode. This is what every current open-source client uses

General order (BikeControl, qdomyos-zwift, zwiftboard, click2keyboard all do this):
1. Connect. (BikeControl v3 also asked for MTU 517 on every platform except web; with bleak on Windows the MTU is negotiated by the OS.)
2. Subscribe to notifications on ASYNC `...0002`.
3. Subscribe to indications on SYNC_TX `...0004`.
4. Write the start frame to SYNC_RX `...0003` (write-without-response is what BikeControl, qdomyos-zwift and zwiftboard use;
   ajchellew and click2keyboard write with response; both are allowed by the characteristic).
5. The device answers on SYNC_TX with a frame that starts with `52 69 64 65 4F 6E` ("RideOn") followed by two bytes; after that plain
   protobuf frames arrive on ASYNC.

Sources: https://github.com/OpenBikeControl/bikecontrol/blob/main/lib/bluetooth/devices/zwift/zwift_device.dart ,
https://github.com/cagnulein/qdomyos-zwift/blob/master/src/zwift_play/zwiftclickremote.cpp ,
https://github.com/cagnulein/qdomyos-zwift/blob/master/src/zwift_play/abstractZapDevice.h (`buildHandshakeStart` = the 6 bytes only),
https://github.com/thezenox/click2keyboard (zwift_click_keys.py), https://www.makinolo.com/blog/2024/07/26/zwift-ride-protocol/ . **[agreed]**

Per device:

| Device | Bytes written | Reply header seen on SYNC_TX | Source |
|---|---|---|---|
| Click v1 | `52 69 64 65 4F 6E` | `RideOn` + `01 03` | BikeControl constants.dart (`RESPONSE_START_CLICK`); plain mode first reported 6 Feb 2024: https://github.com/ajchellew/zwiftplay/pull/3#issuecomment-1929003146 |
| Play fw 1.x | `52 69 64 65 4F 6E` | `RideOn` + `01 04` | BikeControl constants.dart (`RESPONSE_START_PLAY`), zwift_play.dart; works on the Play too: https://github.com/ajchellew/zwiftplay/pull/3#issuecomment-1934594553 |
| Ride | `52 69 64 65 4F 6E` | `RideOn` (Makinolo); BikeControl's Ride class expects `RideOn` + `01 03` | Makinolo Ride post; BikeControl zwift_ride.dart |
| Click v2 (each pod) | `52 69 64 65 4F 6E 02 03`, `00 08 00`, `00 08 10`, 100 ms apart | `RideOn` + `02 03` when unlocked; a locked pod sends an `FF 03 ...` challenge on ASYNC instead | https://github.com/thomaschampagne/zwiftboard/blob/dev/internal/zwift/protocol.go , https://github.com/cmdl-dev/Zwift-Click-V2-Universal-PC-Controller/blob/HEAD/bikebridge/devices/zwift_click_v2.py , https://github.com/jimhoefnagels/ZwiftBridge (main.py), BikeControl zwift_clickv2_left_side.dart / zwift_clickv2_right_side.dart (write `RideOn 02 03`) |
| Click v2, older BikeControl way | `52 69 64 65 4F 6E` then `FF 04 00` | same | https://github.com/OpenBikeControl/bikecontrol/blob/5a67f2ee762a5c6b09e5d959ac20310446fe74eb/lib/bluetooth/devices/zwift/zwift_clickv2.dart (GPL-3.0 era) |

Notes:
- The two bytes after `RideOn` in the reply differ between sources and devices (`01 01` in a 2023 Play capture, `00 09` or `01 03` per Makinolo,
  `01 03` Click, `01 04` Play, `02 03` Click v2). No source knows what they mean. Treat any SYNC_TX frame starting with `RideOn` as "handshake done"
  and ignore the rest. Sources: https://github.com/ajchellew/zwiftplay/blob/main/README.md , Makinolo Play post, BikeControl constants.dart.
- `0x52` ('R') is also the `RIDE_ON` opcode in the opcode table (section 6), so "RideOn" is simply opcode 0x52 followed by `69 64 65 4F 6E`.
- `00 08 00` and `00 08 10` are `GET` requests (opcode 0, field 1 = data object id): object 0 = device info page, object 16 = client/server
  configuration page (my decode against the opcode / data-object tables in
  https://github.com/OpenBikeControl/bikecontrol/blob/v3.0.3%2B26/lib/bluetooth/protocol/zp.pbenum.dart ).
- Makinolo suggests reading SYNC_TX first: if it already returns a `RideOn` frame a session exists, but starting the handshake again is harmless
  (Play post). **[single]**
- If nothing arrives after the handshake, both BikeControl and qdomyos-zwift tell the user to update the controller firmware in Zwift Companion
  (BikeControl TROUBLESHOOTING.md https://github.com/OpenBikeControl/bikecontrol/blob/main/TROUBLESHOOTING.md ; qdomyos-zwift shows an
  "upgrade the firmware" toast after 10 s of silence, zwiftclickremote.cpp). The minimum firmware for plain mode is **[unconfirmed]**:
  the first public reports are Feb 2024 (Click, then Play; Play fw 1.3.0 of Feb 2024 confirmed working in plain mode:
  https://github.com/ajchellew/zwiftplay/pull/3 ).

---

## 5. Encrypted mode (Play fw 1.x and Click v1 only; not needed, documented for completeness)

When it applies: only if you start the handshake with `RideOn` + 2 bytes + your public key. Ride never encrypts (Makinolo Ride post; BikeControl
`supportsEncryption => false` in https://github.com/OpenBikeControl/bikecontrol/blob/v3.0.3%2B26/lib/bluetooth/devices/zwift_ride.dart ).
Click v2 cannot: when BikeControl's author tried, the pod returned an all-zero public key
(https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3345608154 ; the attempt was reverted). **[single]**

### 5.1 Key exchange
1. Make an ECDH key pair on NIST P-256 (secp256r1 / prime256v1).
2. Your public key on the wire = X (32 bytes, big-endian) followed by Y (32 bytes) = the uncompressed point without its leading `0x04`. 64 bytes.
3. Write to SYNC_RX: `52 69 64 65 4F 6E` + 2 bytes + the 64 key bytes (72 bytes in one write).
   - The 2 bytes: `01 02` in captures of the real Zwift app (Makinolo; ajchellew README); `00 09` in the Companion app code and in ajchellew,
     BikeControl v3 and qdomyos-zwift constants. ajchellew notes the value does not seem to matter, only the length does.
4. The device indicates on SYNC_TX: `52 69 64 65 4F 6E` + 2 bytes + its own 64-byte public key (same X||Y format).
   Reply bytes seen: `00 09`, `01 03` (Makinolo), `01 01` (ajchellew capture), `01 03` used as the match in ajchellew's code.

Sources: https://www.makinolo.com/blog/2023/10/08/connecting-to-zwift-play-controllers/ ,
https://github.com/ajchellew/zwiftplay/blob/main/zaplibrary/src/main/java/com/che/zap/device/common/AbstractZapDevice.kt ,
https://github.com/ajchellew/zwiftplay/blob/main/zaplibrary/src/main/java/com/che/zap/crypto/EncryptionUtils.kt ,
https://github.com/OpenBikeControl/bikecontrol/blob/v3.0.3%2B26/lib/bluetooth/devices/base_device.dart . **[agreed]**

### 5.2 Key derivation
- Shared secret = ECDH(your private key, device public key) = the 32-byte X coordinate.
- HKDF with SHA-256; input key = the shared secret; **salt = device public key (64 bytes) followed by your public key (64 bytes)**, in that order;
  info = empty; output length = 36 bytes.
- Output bytes 0..31 = AES-256 key. Output bytes 32..35 = 4-byte IV prefix.

Sources: Makinolo Play post (salt order, 36 bytes, SHA-256);
https://github.com/ajchellew/zwiftplay/blob/main/zaplibrary/src/main/java/com/che/zap/crypto/ZapCrypto.kt (split 32 + 4; empty info in EncryptionUtils.kt);
https://github.com/ajchellew/zwiftplay/blob/main/Windows/ConsoleApp/Zap/Crypto/ZapCrypto.cs ;
https://github.com/OpenBikeControl/bikecontrol/blob/v3.0.3%2B26/lib/utils/crypto/zap_crypto.dart . **[agreed]**

### 5.3 Packet layout and AES-CCM parameters
`[counter: 4 bytes][ciphertext: n bytes][tag: 4 bytes]`
- Cipher: AES-256-CCM. Tag (MIC) length 4 bytes. No associated data.
- Nonce = 8 bytes = IV prefix (4 bytes from HKDF) followed by the 4 counter bytes exactly as they appear in the packet.
- After decryption the first byte is the message type (section 6) and the rest is protobuf.
- The device keeps one counter for everything it sends (SYNC_TX and ASYNC share it); your own counter starts at 0 and goes up by one per message you send.
- Counter byte order: little-endian according to Makinolo and to captures of the Zwift app's own writes (`00 00 00 00`, `01 00 00 00`, ...).
  ajchellew's and BikeControl's *encrypt* code writes their counter big-endian. For decrypting it makes no difference (the nonce uses the bytes as
  received). For sending: **[unconfirmed]** which order the device needs; little-endian matches the official app.
- A plaintext message shorter than counter + tag (8 bytes) cannot be an encrypted packet; ajchellew's code only tries to decrypt frames longer than 8 bytes.

Sources: Makinolo Play post; ZapCrypto.kt; AbstractZapDevice.kt; https://github.com/ajchellew/zwiftplay/blob/main/README.md (capture). **[agreed, except send-side byte order]**

### 5.4 Traps other implementers hit
- The 64-byte keys must be fixed length. The Kotlin and Dart helpers build X and Y at their minimal length, so a coordinate with a leading zero
  byte (about 1 key in 128) gives a short key. In Python, take `public_bytes(X962, UncompressedPoint)[1:]`, which is always 64 bytes.
- .NET's `AesCcm` takes ciphertext and tag as separate arguments; BouncyCastle (Java) and Python's `cryptography` take ciphertext with the tag
  appended (ajchellew README mentions losing time on this).
- The non-working encrypted path in https://github.com/jat255/zwift_click_handling (app.py) differs from the scheme above in three ways:
  HKDF info was a non-empty string, the salt used both keys with their `0x04` prefix, and the tag was passed where `cryptography` expects
  associated data. A Python version that follows the scheme above (empty info, 64-byte keys in the salt, ciphertext + tag in one buffer, `00 09`
  marker) is in https://github.com/szebemate/mywhoosh-zwift-click-openbike-gateway (src/openbikecontrol_server/__init__.py); its README shows a
  successful session on a device named "Zwift Click" with `0x37` frames, i.e. a Click v1. **[single, not verified by me]**

---

## 6. Notification framing

Every frame (after decryption, if encrypted) = 1 type byte + a protobuf message. The type byte is not part of the protobuf.

| Type byte | Name | Meaning | Devices | Source |
|---|---|---|---|---|
| `0x07` | keypad status (Play) | button states + paddle | Play fw 1.x | Makinolo Play post; ajchellew ZapConstants.kt; BikeControl constants.dart **[agreed]** |
| `0x15` (21) | idle / empty | single byte, about once a second, also while buttons are held | Play, Click v1, Ride | Makinolo; ajchellew; BikeControl **[agreed]** |
| `0x19` (25) | battery (`BATTERY_NOTIF`) | field 1 = charging state, field 2 = percent, field 3 = source | all | ajchellew BatteryStatus.kt; BikeControl zp.pb.dart **[agreed]** |
| `0x1A` | battery status | charge state, percent, time to empty/full | Ride (handled as a special case) | BikeControl zwift_ride.dart **[single]** |
| `0x23` (35) | `CONTROLLER_NOTIFICATION` | 32-bit button bitmap + analogue list | Ride, Click v2, Play fw 2 | Makinolo Ride post; BikeControl; qdomyos-zwift; zwiftboard **[agreed]** |
| `0x2A` (42) | `LOG_DATA` | device log line | Ride, Click v2 | BikeControl zp.pbenum.dart; zwiftboard AGENTS.md **[agreed]** |
| `0x37` (55) | keypad status (Click v1) | two varints | Click v1 | ajchellew; BikeControl; qdomyos-zwift **[agreed]** |
| `0x3C` (60) | `GET_RESPONSE` | field 1 = data object id, field 2 = bytes | reply to opcode 0 | BikeControl zp.pb.dart; Makinolo Ride post **[agreed]** |
| `0x3E` (62) | `STATUS_RESPONSE` | field 1 = command, field 2 = status (0 = success) | | BikeControl zp.pb.dart **[single]** |
| `0x52` | `RIDE_ON` | handshake echo ("RideOn...") on SYNC_TX | all | BikeControl zp.pbenum.dart; zwiftboard **[agreed]** |
| `0xFE` | `LOST_CONTROL` / disconnect | one byte; seen when another host (Zwift via a KICKR Core) takes the device | | ajchellew ZapConstants.kt; BikeControl zp.pbenum.dart **[agreed]** |
| `0xFF` | `VENDOR_MESSAGE` | Click v2 / Ride V2 unlock traffic and status: `FF 03 ...` challenge, `FF 05 ...` status (section 9) | Click v2, Ride V2 | BikeControl; zwiftboard **[agreed]** |

Opcode table source (generated from Zwift's own protobuf names): https://github.com/OpenBikeControl/bikecontrol/blob/v3.0.3%2B26/lib/bluetooth/protocol/zp.pbenum.dart
(GET 0, DEV_INFO_STATUS 1, BLE_SECURITY_REQUEST 2, TRAINER_NOTIF 3, TRAINER_CONFIG_SET 4, DEV_INFO_SET 12, POWER_OFF 15, RESET 24, BATTERY_NOTIF 25,
CONTROLLER_NOTIFICATION 35, LOG_DATA 42, GET_RESPONSE 60, STATUS_RESPONSE 62, SET 63, SET_RESPONSE 64, LOG_LEVEL_SET 65, RIDE_ON 82, LOST_CONTROL 254,
VENDOR_MESSAGE 255).

Frames repeat: the same state is sent several times, so act only on changes (BikeControl zwift_device.dart; ajchellew ZwiftPlay.kt). On the Click v2
pair every right-pod press arrives from both pods (section 9.4).

---

## 7. Button message layouts

Polarity everywhere: **0 = pressed, 1 = released** (Play / Click v1 enums), **cleared bit = pressed** (Ride / Click v2 bitmap).
Sources: Makinolo (both posts); ajchellew ControllerNotification.kt / ClickNotification.kt (`BTN_PRESSED = 0`);
https://github.com/OpenBikeControl/bikecontrol/blob/v3.0.3%2B26/lib/bluetooth/protocol/zwift.proto ; qdomyos-zwift abstractZapDevice.h. **[agreed]**

Parsing tip: all fields below are varints (wire type 0) except the nested analogue entries (wire type 2). Treat a missing field as "released"
(the generated protobuf default would read a missing field as 0 = pressed).

### 7.1 Click v1: type `0x37`

| Field | Tag byte | Type | Meaning |
|---|---|---|---|
| 1 | `0x08` | varint enum | "+" button: 0 pressed, 1 released |
| 2 | `0x10` | varint enum | "-" button: 0 pressed, 1 released |

Examples (unencrypted, from a real Click, https://github.com/ajchellew/zwiftplay/pull/3#issuecomment-1929016996 and
https://github.com/ajchellew/zwiftplay/blob/main/zaplibrary/src/test/java/com/che/zap/ZwiftClickTest.kt ):
- `37 08 01 10 01` = nothing pressed
- `37 08 00 10 01` = "+" pressed
- `37 08 01 10 00` = "-" pressed

Sources for the layout: ClickNotification.kt, zwift.proto (`ClickKeyPadStatus`), qdomyos-zwift abstractZapDevice.h (checks byte 2 and byte 4 of a
5-byte frame), https://github.com/thezenox/click2keyboard . **[agreed]**

### 7.2 Play fw 1.x: type `0x07`

| Field | Tag | Type | Meaning (right pad / left pad) |
|---|---|---|---|
| 1 | `0x08` | enum | which pad: 0 = RIGHT, 1 = LEFT |
| 2 | `0x10` | enum | Y / D-pad up |
| 3 | `0x18` | enum | Z / D-pad left |
| 4 | `0x20` | enum | A / D-pad right |
| 5 | `0x28` | enum | B / D-pad down |
| 6 | `0x30` | enum | side ("shoulder" / shift) button. Makinolo's table has fields 6 and 7 the other way round: see section 13 |
| 7 | `0x38` | enum | power (on/off) button |
| 8 | `0x40` | sint32 (zigzag) | orange paddle, -100..100. 0 = centred |
| 9 | `0x48` | sint32 (zigzag) | second analogue axis; Makinolo: brake force (raw 0..200 = 0..100 after zigzag); ajchellew: unknown |

- Zigzag decode: `value = (n >> 1) ^ -(n & 1)`.
- Sign of field 8: on the left pad negative when steering and positive when braking, the opposite on the right pad (ajchellew
  ControllerNotification.kt). qdomyos-zwift treats raw `C7 01` (= -100) on the right pad and `C8 01` (= +100) on the left pad as the "shift"
  pull of the paddle (abstractZapDevice.h). BikeControl treats |field 8| == 100 as a paddle press (zwift_play.dart). Use the absolute value and a threshold.
- Makinolo: a second byte (`0x01`) appears once travel passes about 70 %; that is just the varint continuation byte, needed from raw 128
  upwards (= 64 after zigzag).

Examples (Makinolo Play post; decodes re-checked by me):
- `07 08 00 10 01 18 01 20 00 28 01 30 01 38 01 40 00 48 00` = right pad, A pressed, paddle centred
- `07 08 00 10 01 18 01 20 01 28 01 30 01 38 01 40 BE 01 48 00` = right pad, field 8 raw 190 = +95
- `07 08 00 10 01 18 01 20 01 28 01 30 01 38 01 40 6B 48 00` = right pad, field 8 raw 107 = -54
- `07 08 00 10 01 18 01 20 01 28 01 30 01 38 01 40 00 48 C8 01` = right pad, field 9 raw 200 = +100 (full brake per Makinolo)

Sources: Makinolo Play post; ControllerNotification.kt (notes it was written against Play firmware 1.2.1); zwift.proto (`PlayKeyPadStatus`);
https://github.com/OpenBikeControl/bikecontrol/blob/main/lib/bluetooth/devices/zwift/zwift_play.dart .

### 7.3 Ride, Click v2, Play fw 2: type `0x23` (`CONTROLLER_NOTIFICATION`)

| Field | Tag | Type | Meaning |
|---|---|---|---|
| 1 | `0x08` | uint32 varint | button bitmap; bit = 1 released, bit = 0 pressed. Idle = `0xFFFFFFFF` = bytes `FF FF FF FF 0F` |
| 3 | `0x1A` | repeated message | analogue entries: {field 1 = sensor/location id (0 = left paddle, 1 = right paddle, 2 and 3 unused), field 2 = sint32 value -100..100}. This is the layout in Zwift's own message definition (`analogEventList = 3`) and in BikeControl's parser |
| 2 | `0x12` | message | older captures (Makinolo, 2024) carry the same entries one level deeper: field 2 -> repeated field 1 -> {1 = id, 2 = value}. qdomyos-zwift accepts field 2 or field 3 |

Bitmap bits (BikeControl zwift_ride.dart, qdomyos-zwift abstractZapDevice.h, OpenBridge zwift_ride.py all use this contiguous table; Makinolo's
published enum differs from bit 7 upwards: see section 13):

| Mask | Ride button | Click v2 button |
|---|---|---|
| `0x0001` | D-pad left | left pod: left arrow |
| `0x0002` | D-pad up | left pod: up |
| `0x0004` | D-pad right | left pod: right |
| `0x0008` | D-pad down | left pod: down |
| `0x0010` | A | right pod: A |
| `0x0020` | B | right pod: B |
| `0x0040` | Y | right pod: Y |
| `0x0080` | Z | right pod: Z |
| `0x0100` | left shift up (upper shifter) | left pod: "-" |
| `0x0200` | left shift down (lower shifter) | |
| `0x0400` | left power-up button | |
| `0x0800` | left on/off | |
| `0x1000` | right shift up | right pod: "+" |
| `0x2000` | right shift down | |
| `0x4000` | right power-up button | |
| `0x8000` | right on/off | |

Click v2 subset source: https://github.com/thomaschampagne/zwiftboard/blob/dev/internal/zwift/protocol.go (hardware-tested).

Examples:
- `23 08 FF FF FF FF 0F` = nothing pressed (OpenBridge zwift_click_v2.py; BikeControl controller_keep_alive.dart uses the payload `08 FF FF FF FF 0F` as the released state)
- `23 08 FF DF FF FF 0F` = bit `0x1000` cleared = Click v2 "+" / Ride right shift up (OpenBridge; my decode)
- `23 08 FF FD FF FF 0F` = bit `0x0100` cleared = Click v2 "-" / Ride left shift up
- `23 08 FE FF FF FF 0F` = left arrow; `...FD...` = up; `...FB...` = right; `...F7...` = down (OpenBridge; my decode)
- `23 08 FE FF FF FF 0F 12 18 0A 04 08 00 10 00 0A 04 08 01 10 00 0A 04 08 02 10 00 0A 04 08 03 10 00` = Ride, left arrow pressed, four
  analogue entries (ids 0-3) all 0, in the older field-2 nesting (Makinolo Ride post; my decode)
- No captured example of the field-3 analogue form was found. **[unconfirmed byte example]**

Paddle thresholds in use: BikeControl counts |value| >= 25 as a paddle press (zwift_ride.dart), qdomyos-zwift >= 90 (abstractZapDevice.h).
BikeControl's emulator sends the left paddle as negative and the right as positive for "outward" (steering) and the reverse for braking
(https://github.com/OpenBikeControl/bikecontrol/blob/main/lib/bluetooth/devices/zwift/ride_controller_press.dart ). **[single]**

The Ride's right-hand buttons arrive through the LEFT controller's connection; connect only to the left one (Makinolo Ride post; BikeControl
bluetooth_device.dart maps the right-side advert to nothing). **[agreed]**

---

## 8. Things you can write to SYNC_RX

| Bytes | Meaning | Source |
|---|---|---|
| `52 69 64 65 4F 6E` | start / "RideOn" (also used as a liveness ping by zwiftboard) | section 4 |
| `12 12 08 0A 06 08 02 10 00 18 20` | vibrate (Play, Ride). Opcode `0x12`; nested fields: param1 = 2, param2 = 0, haptic pattern = 32 (my decode). Makinolo: last byte selects one of 123 patterns | BikeControl zwift_device.dart (`VIBRATE_PATTERN` + `0x20`); Makinolo Play post; zwift.proto `PlayCommand` |
| `18` | reset / reboot the device (opcode 24, no body). Makinolo lists `18 05` | BikeControl zwift_ride.dart `sendCommand(Opcode.RESET, null)`; zwiftboard ble.go (`resetPod`); Makinolo Play post |
| `00 08 00` | GET device info page; reply e.g. `3C 08 00 12 2D 0A 2B 12 04 00 00 00 01 1A 09 5A 77 69 66 74 20 53 46 32 32 0F 30 38 2D 46 39 36 43 36 32 46 33 33 41 41 43 3A 03 42 2E 30 48 01 50 08` = firmware bytes `00 00 00 01`, name "Zwift SF2", serial "08-F96C62F33AAC", hardware "B.0", manufacturer id 1, product id 8 (my decode) | Makinolo Ride post |
| `00 08 10` | GET client/server configuration page (used as a keep-alive by OpenBridge and ZwiftBridge) | zwiftboard protocol.go; OpenBridge zwift_click_v2.py |
| `00 08 83 06` | GET battery state (object 771) | comment in BikeControl v3 zwift_clickv2.dart |
| `00 08 80 08` | GET controller input config (object 1024) | same |
| `41 08 05` | set log level to trace | same |
| `FF 04 00` (+ optional bytes) | Click v2 / Ride V2 vendor message: unlock reply or bare ack (section 9) | BikeControl zwift_unlock.dart; zwiftboard unlock.go |

In encrypted mode every one of these must be encrypted as in section 5.3 before writing.

---

## 9. Keep-alive and "unlock"

### 9.1 Click v1, Play fw 1.x, Ride (firmware up to 1.2.x)
- No keep-alive or unlock is used by any source: BikeControl, qdomyos-zwift, ajchellew and click2keyboard write the handshake once and then
  only listen. The Play sends an idle `0x15` frame about once a second and the Ride a periodic `0x19` or `0x15` (Makinolo, both posts).
  **[agreed that no keep-alive is sent; whether one is ever needed on a long ride is unconfirmed]**
- Idle-sleep timing for these devices was not found in any source. **[unconfirmed]**

### 9.2 Click v2: what is confirmed
- Reported behaviour since firmware 1.1.0: buttons work at first, then stop about one minute after connecting; after a reconnect they stay dead
  until the pod has been left to switch off. Zwift Companion shows the same. https://github.com/OpenBikeControl/bikecontrol/issues/68 (original report)
  and https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3345608154 . **[agreed]**
- Cause: a time-limited unlock (about 24 h) that only Zwift's servers can grant. Flow, as documented by zwiftboard and matching BikeControl's
  observations: the pod sends a vendor frame `FF 03 00 <payload>` on ASYNC (not SYNC_TX); the Zwift game posts the payload to a Zwift server
  endpoint with the rider's account token and writes the server's answer back as `FF 04 00 <reply>` on SYNC_RX. The payloads differ on every
  connection and replaying an old one has no effect. Captured examples of what the Zwift app wrote:
  `FF 04 00 0A 15 40 E9 D9 C9 6B 74 63 C2 7F 1B 4E 4D 9F 1C B1 20 5D 88 2E D7 CE` and
  `FF 04 00 0A 15 B2 63 24 0A 31 D6 C6 B8 1F C1 29 D6 A4 E9 9D FF FC B9 FC 41 8D` (= `FF 04 00` + protobuf field 1, 21 bytes).
  Sources: https://github.com/thomaschampagne/zwiftboard/blob/dev/AGENTS.md , https://github.com/thomaschampagne/zwiftboard/blob/dev/internal/ble/unlock.go ,
  https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3352211048 , https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3352567617 ,
  https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3566866291 . **[agreed]**
- A bare `FF 04 00` does NOT grant or renew the unlock. zwiftboard tested this on hardware (Oct 2026); at most it keeps an already-unlocked pod
  streaming. BikeControl sends `RideOn` + `FF 04 00` only when it believes the pod was unlocked in the last 24 h (zwift_unlock.dart). **[agreed]**
- Only the LEFT pod is locked. The RIGHT pod's buttons (Y, Z, A, B, "+") decode without any unlock.
  Sources: https://bikecontrol.app/blog/zwift-click-v2-with-other-trainer-apps/ , https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-4642856661 ,
  https://github.com/MaximumTrainer/MaximumTrainer_Redux/pull/307 , zwiftboard AGENTS.md. **[agreed]**
- How to tell locked from unlocked after the handshake: unlocked = `RideOn...` echo on SYNC_TX; locked = an `FF 03` frame on ASYNC
  (zwiftboard protocol.go; https://github.com/cagnulein/qdomyos-zwift/pull/4743 ). **[agreed]**
- With an expired unlock the left pod's buttons go silent roughly 45-65 s after connecting while status frames (`2A`, `FF 05`, `19 10 xx`, RideOn
  echo) keep arriving, so "frames are still coming" does not prove the buttons work (zwiftboard AGENTS.md). **[single]**
- The official way to get the unlock: connect the Click v2 in the Zwift game app (not Companion; no subscription needed) for 10-30 s, press a
  button, quit Zwift properly (a force-close reportedly does not count), then connect your own app. Lasts about 24 h.
  Sources: https://github.com/OpenBikeControl/bikecontrol/blob/main/TROUBLESHOOTING.md , https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3378490272 ,
  https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3748323553 . **[agreed]**

### 9.3 Click v2: the idle drop (separate from the unlock)
- A lone RIGHT pod drops its link about 65 s (measured 64-72 s) after the last frame it sent itself (i.e. after the last button press), whatever
  the host writes: `RideOn`, `RideOn 02 03`, `00 08 00`, `00 08 10` were all tried on Windows without effect. Source: zwiftboard AGENTS.md and ble.go. **[single, hardware-tested]**
- Connecting BOTH pods (each with its own handshake) is reported stable: MaximumTrainer measured 30 min+, zwiftboard 10 min+ idle without drops.
  Sources: https://github.com/MaximumTrainer/MaximumTrainer_Redux/pull/307 , zwiftboard AGENTS.md. **[agreed]**
- zwiftboard's mitigations: write `RideOn` to SYNC_RX every 3 s purely as a liveness probe (a failed write is its only disconnect signal);
  after 55 s without any frame from a pod, write the single byte `18` so the pod reboots on the host's schedule and re-advertises within seconds
  instead of sleeping for 30-40 s; reconnect only after seeing the pod advertise again; if nothing at all is heard for 15 s after that reset, drop the
  session and reconnect. Source: https://github.com/thomaschampagne/zwiftboard/blob/dev/internal/ble/ble.go . **[single]**
- BikeControl's "restart the left pod about every minute" mode does the same thing with the reset opcode; the pod is away for 1-3 s and presses in
  that window are lost (blog post above; https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3356590199 ). **[agreed]**
- Other projects send `00 08 10` every 2-5 s (OpenBridge, ZwiftBridge) or `RideOn` every 3 s (qdomyos-zwift PR 4743, not merged) and describe that
  as a keep-alive. zwiftboard's tests contradict that it keeps a lone pod awake. **[disagreement, see section 13]**
- BikeControl 6.5.0 (Aug 2026) says a right pod used alone no longer falls asleep; the code that does it (`ClickLogic`) is published only as an
  empty stub (https://github.com/OpenBikeControl/bikecontrol/blob/main/prop_public/lib/devices/click_logic.dart ; changelog
  https://github.com/OpenBikeControl/bikecontrol/blob/main/CHANGELOG.md ). Its status names suggest it needs the left pod in range. **[unconfirmed how]**

### 9.4 Click v2: pair behaviour
- The left pod is the pair's Bluetooth anchor; the right pod mirrors its state to it over a private radio link. Right-pod presses arrive as the same
  frame from BOTH pods; left-pod presses arrive only from the left pod. Merge the two streams and act on changes only. Source: zwiftboard AGENTS.md. **[single]**
- Practical layout for shifting without any unlock: connect both pods, use only right-pod buttons ("+" up; B, or another right-pod button, down).
  This is what BikeControl's "right side only" mode and MaximumTrainer do (blog post; PR 307). **[agreed]**

### 9.5 The `FF 05` frames
- Example from a Click v2: `FF 05 00 EA 05 19 0A 0C 35 38 44 31 35 41 42 42 34 33 36 33 10 01 18 84 07 20 08 28 09 30 19`.
  My decode: `FF` vendor, `05 00`, then protobuf field 93 (length 25) containing field 1 = ASCII "58D15ABB4363" (the pod's MAC), field 2 = 1,
  field 3 = 900, field 4 = 8, field 5 = 9, field 6 = 25. A variant starts `FF 05 00 FA 05` (field 95). Other captured variants carry field 2 = 0
  and field 3 = 15. Sources: https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3345608154 ,
  https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3451222259 .
- Meaning: BikeControl (GPL-era code) treated a frame starting `FF 05 00 EA 05` or `FF 05 00 FA 05` as "the pod has stopped sending button
  events" and offered a reset; zwiftboard calls `FF 05` a routine battery/status frame and ignores it. **[unconfirmed]**

### 9.6 Server-side unlock from your own app (not recommended; listed because it exists)
- zwiftboard signs in to Zwift with the rider's email and password, keeps a session token, and for each `FF 03 00 <payload>` challenge posts the
  payload to `https://us-or-rly101.zwift.com/api/d-lock-service/device/authenticate`, then writes `FF 04 00 <reply>`. Source: zwiftboard AGENTS.md
  and unlock.go (MIT). **[single; not tested or called by me]**
- This needs the owner's Zwift credentials inside the app and uses an undocumented Zwift service that can change or be withdrawn at any time.
  Whether it is allowed by Zwift's terms was not checked.

### 9.7 Zwift Ride "V2" (Ride firmware 1.3 or newer)
- BikeControl treats a Ride reporting firmware >= 1.3.0 as locked the same way as the Click v2 (daily unlock through Zwift). A locked unit hides
  its Zwift service entirely until unlocked, so service discovery finds no `fc82` / `00000001-...` service. Ride firmware up to 1.2.0 is unaffected.
  Sources: https://github.com/OpenBikeControl/bikecontrol/blob/main/lib/bluetooth/devices/zwift/zwift_ride.dart ,
  https://bikecontrol.app/blog/zwift-click-v2-with-other-trainer-apps/ . **[single]**

---

## 10. Gotchas

Firmware
- Click v1: BikeControl lists 1.1.0 as the latest it knows (zwift_click.dart). Play fw 1.x: 1.3.1 (zwift_play.dart). Ride: 1.2.0 is the last
  firmware that works without the unlock (zwift_ride.dart). Click v2: 1.0.2 (seen on a new unit), 1.1.0, then 1.2.0 on 16 Mar 2026; BikeControl's author
  advises against updating controller firmware unless needed (https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-4091990154 ,
  https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-4642856661 ).
- Play firmware 2.0.1 (released late May 2026) merges the two Play controllers into one Bluetooth connection; BikeControl 5.6.0 handles it as a
  Ride-protocol device with type byte `0x0E`. Sources: https://zwiftinsider.com/zwift-play-firmware-201/ ,
  https://forums.zwift.com/t/zwift-ride-controllers-update/668930 , BikeControl CHANGELOG.md and zwift_play_fw2.dart. Whether the pads must first be
  linked in Companion, whether bonding is required, and which pad advertises `0x0E` are **[unconfirmed]**.
- Ride firmware from January 2025 moved the service to `FC82`; older units expose the 128-bit service (Makinolo Ride post).
- A firmware update can only be done from Zwift Companion, and Companion cannot reach a controller that is connected to a game session
  (https://zwiftinsider.com/zwift-play-firmware-201/ ).

Connection
- One connection at a time per controller: close Zwift, Zwift Companion and any other tool first. Sources: zwiftboard README
  (https://github.com/thomaschampagne/zwiftboard/blob/dev/README.md ), BikeControl TROUBLESHOOTING.md. **[agreed]**
- Wake by pressing a button; the LED pulses blue while advertising, goes solid when connected and then turns off to save battery although the
  link stays up. A Click that has been disconnected switches itself off after about a minute. Sources: click2keyboard, zwiftboard README,
  https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3299133038 . **[agreed]**
- Two hosts trying to hold the same Click leave it unresponsive until it has been left idle for about 20 s and is then connected cleanly
  (README of https://github.com/michalbychawski/zwift-click-bridge ). **[single]**
- Play fw 1.x and Click v2 need two simultaneous connections (left + right). Ride and Play fw 2 need one.

Windows / bleak
- None of the Windows tools pairs the controllers in Windows settings; they connect by address after a scan (zwiftboard, click2keyboard,
  my-zwift-click, OpenBridge). **[agreed; nothing found saying pairing is needed]**
- WinRT can return an incomplete service list right after connecting; zwiftboard enumerates with retries and matches characteristics by UUID
  (AGENTS.md). In bleak the equivalent knob is `BleakClient(address, winrt={"use_cached_services": False})`
  (https://github.com/hbldh/bleak/blob/develop/bleak/backends/winrt/client.py ). Relevant because the Ride changed its service UUID in a firmware
  update and a locked Ride V2 hides the service.
- Connect one device at a time (zwiftboard serialises connects on Windows) and reconnect only after a fresh advertisement from the device;
  blind reconnects to a sleeping pod piled up GATT sessions in zwiftboard's Windows stack (AGENTS.md; that leak is specific to its Go library,
  the scan-gated reconnect is still the safer pattern).
- SYNC_TX is indicate-only; `start_notify` in bleak handles indications too. `start_notify(..., force_indicate=True)` exists for characteristics
  that offer both (https://bleak.readthedocs.io/en/latest/backends/windows.html ).
- jat255 saw a permission error subscribing to the Service Changed characteristic on Windows; it is not needed (app.py comment,
  https://github.com/jat255/zwift_click_handling ).
- The encrypted handshake is a 72-byte write: needs an ATT MTU of at least 75 for write-without-response, otherwise write with response.

---

## 11. Crypto primitives and Python packages

Needed only for section 5 (never for Ride, Click v2, or plain-mode Play / Click v1):

| Primitive | Python `cryptography` (pyca) |
|---|---|
| ECDH on P-256 | `ec.generate_private_key(ec.SECP256R1())`, `private_key.exchange(ec.ECDH(), peer_public_key)`; peer key from `ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), b"\x04" + raw64)`; own key bytes `public_key().public_bytes(Encoding.X962, PublicFormat.UncompressedPoint)[1:]` |
| HKDF-SHA256, 36 bytes | `HKDF(algorithm=hashes.SHA256(), length=36, salt=device_pub64 + own_pub64, info=None)`; `info=None` means empty (https://cryptography.io/en/latest/hazmat/primitives/key-derivation-functions/ ) |
| AES-256-CCM, 4-byte tag, 8-byte nonce | `AESCCM(key32, tag_length=4)`; `decrypt(nonce, ciphertext_plus_tag, None)`; allowed tag lengths 4-16 (even), nonce 7-13 bytes, keys 128/192/256 bit (https://cryptography.io/en/latest/hazmat/primitives/aead/ ) |

- So `cryptography` covers all three. HKDF can also be done with the standard library (`hmac` + `hashlib`); ECDH P-256 and AES-CCM are not in the
  standard library.
- Local facts (checked read-only on this PC): the project venv has bleak 3.1.0 and winrt-runtime 4.1.0; `cryptography` and `protobuf` are NOT
  installed. `cryptography` ships a compiled module; the project notes say this PC's application-control policy has blocked another package's
  DLLs before, so whether it would load here is untested. The plain mode avoids the question entirely.
- No protobuf package is needed: the button messages are a handful of varints (click2keyboard and zwiftboard both parse them by hand).

---

## 12. Licences of the sources (re-implement from the facts, do not copy code)

| Project | Licence | Note |
|---|---|---|
| OpenBikeControl/bikecontrol (was jonasbark/swiftcontrol), current `main` | "Non-Commercial Software License Agreement" v1.0 (personal / educational / evaluation use; no commercial use) | https://github.com/OpenBikeControl/bikecontrol/blob/main/LICENSE . The `prop_public` package has the same licence, and its Click v2 logic and unlock bridge are stubs |
| same repo up to the tag `gpl3` (includes v3.0.3 with `zwift.proto` and the crypto code) | GPL-3.0 | https://github.com/OpenBikeControl/bikecontrol/tree/gpl3 ; the LICENSE notice on `main` states the split |
| ajchellew/zwiftplay | no licence file (all rights reserved by default) | https://github.com/ajchellew/zwiftplay |
| Makinolo blog | blog text, no licence stated | https://www.makinolo.com/blog/2023/10/08/connecting-to-zwift-play-controllers/ |
| cagnulein/qdomyos-zwift | GPL-3.0 | https://github.com/cagnulein/qdomyos-zwift |
| thomaschampagne/zwiftboard (Go) | MIT | https://github.com/thomaschampagne/zwiftboard |
| jat255/zwift_click_handling (Python, bleak) | MIT | https://github.com/jat255/zwift_click_handling |
| thezenox/click2keyboard (Python, bleak, Windows) | MIT | https://github.com/thezenox/click2keyboard |
| cmdl-dev/Zwift-Click-V2-Universal-PC-Controller "OpenBridge" (Python, bleak) | MIT | https://github.com/cmdl-dev/Zwift-Click-V2-Universal-PC-Controller |
| lukasz-toporek/my-zwift-click (Node, Windows) | MIT | https://github.com/lukasz-toporek/my-zwift-click |
| MaximumTrainer/MaximumTrainer_Redux | GPL-3.0 | https://github.com/MaximumTrainer/MaximumTrainer_Redux |
| jimhoefnagels/ZwiftBridge (Python) | no licence file | https://github.com/jimhoefnagels/ZwiftBridge |
| greatericontop2/vshift (Python, bleak; its README says it was never run on real hardware) | no licence file | https://github.com/greatericontop2/vshift |
| szebemate/mywhoosh-zwift-click-openbike-gateway (Python) | no licence file in the repo | https://github.com/szebemate/mywhoosh-zwift-click-openbike-gateway |
| zacharyedwardbull/pycycling (Python, bleak; Sterzo etc.) | MIT | https://github.com/zacharyedwardbull/pycycling |
| hbldh/bleak | MIT | https://github.com/hbldh/bleak |

No Python package named "pyzwiftplay" was found.

---

## 13. Where sources disagree, and what could not be confirmed

1. **Ride bitmap bits from Z upwards.** Makinolo's published enum jumps from Y = 0x40 to Z = 0x100 and from 0x4000 to 0x10000 (he wrote it from a
   capture without owning a Ride). BikeControl's parser, qdomyos-zwift and OpenBridge use the contiguous 16 bits in section 7.3, and the Click v2
   captures fit the contiguous table ("-" = 0x100, "+" = 0x1000). Use the contiguous table. BikeControl's old `zwift.proto` still carries
   Makinolo's values, but its parser does not use them.
2. **Play fields 6 and 7.** Makinolo: 6 = on/off, 7 = shifter. ajchellew, BikeControl and qdomyos-zwift: 6 = side/shift button, 7 = power.
   Three against one; use 6 = side button.
3. **Play brake.** Makinolo: brake force on field 9. ajchellew: braking is the opposite sign of steering on field 8, field 9 unknown. Log both on a
   real device before relying on either.
4. **Ride analogue list** in field 2 (nested, 2024 capture) or field 3 (flat; BikeControl and Zwift's own definition). Accept both.
5. **Type bytes in qdomyos-zwift.** Its scanner comments call 11 (0x0B) a Click "v1" and treat 7 as a left controller, against Makinolo, ajchellew,
   BikeControl and zwiftboard (9 = Click v1, 0x0B = Click v2 left, 7 = Ride right). Use the majority table in section 2.1.
6. **Click v2 keep-alive.** `00 08 10` / `RideOn` writes are called a keep-alive by OpenBridge, ZwiftBridge and qdomyos-zwift PR 4743; zwiftboard's
   hardware tests say no write keeps a lone right pod awake and that connecting both pods (plus a scheduled reset) is what works.
7. **Meaning of `FF 05` frames** (section 9.5).
8. **Handshake header bytes** after `RideOn` (request `01 02` vs `00 09`; reply `01 01`, `00 09`, `01 03`, `01 04`, `02 03`): meaning unknown,
   apparently irrelevant.
9. **Send-side counter byte order** in encrypted mode (section 5.3).
10. **Ride local name** (`Zwift Ride` vs `Zwift SF2`).
11. **Click v2 right pod alone**: BikeControl says it works alone since 6.5.0 by a method that is not published; zwiftboard and MaximumTrainer say
    connect both.
12. Not found anywhere: idle-sleep timing of Click v1 / Play / Ride; minimum firmware for plain mode; a byte example of Play fw 2 traffic;
    whether Play fw 2 needs OS bonding; real-hardware confirmation of the `...0100` / `...0101` characteristics on the Click v2.
13. Click v2 firmware 1.0.2 may not have had the lock (the BikeControl author saw events keep flowing on 1.0.2, another developer says the original
    firmware has the problem too): https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3345608154 ,
    https://github.com/OpenBikeControl/bikecontrol/issues/68#issuecomment-3353113228 . **[unconfirmed]**

---

## 14. Other controllers that would be cheap to add to the same client

- **Elite Sterzo Smart (steering).** Service `347b0001-7635-408b-8918-8ff3949ce592`; measurement notify `347b0030-...` (one little-endian float32 =
  angle in degrees); control point write `347b0031-...`; challenge indicate `347b0032-...`. Sequence: subscribe, write `03 10`, read the 16-bit
  challenge from bytes 2-3 (big-endian) of the indication, write `03 11 <code1> <code2>` (codes from a lookup table indexed by the challenge),
  then `02 02`. Ready-made in Python + bleak (MIT): https://github.com/zacharyedwardbull/pycycling/blob/master/pycycling/sterzo.py
- **Wahoo KICKR BIKE / KICKR BIKE SHIFT buttons.** Service `a026ee0d-0a7d-4ab3-97fa-f1500f9feb8b`, notify characteristic
  `a026e03c-0a7d-4ab3-97fa-f1500f9feb8b`. 3-byte frames: bytes 0-1 = button code (`0001` right up, `8000` right down, `0200` left up, `0400` left
  down, `0004` / `0002` right shift up / down, `1000` / `0800` left shift up / down, `0008` / `2000` right / left steer, `4000` / `0100` right / left
  brake), byte 2 = top bit pressed flag + 7-bit rolling counter. Source (GPL-3.0 tag):
  https://github.com/OpenBikeControl/bikecontrol/blob/gpl3/lib/bluetooth/devices/wahoo/wahoo_kickr_bike_shift.dart
- **Shimano Di2 (D-Fly channels).** Service `000018ef-5348-494d-414e-4f5f424c4500` (alternative `000018ff-...`), characteristic
  `00002ac2-5348-494d-414e-4f5f424c4500` (indicate): after the first byte, one byte per D-Fly channel; any change of a channel's byte is a button
  event. The rider must assign the hood buttons to D-Fly channels in Shimano's E-TUBE app. Source (GPL-3.0 tag):
  https://github.com/OpenBikeControl/bikecontrol/blob/gpl3/lib/bluetooth/devices/shimano/shimano_di2.dart
- **CYCPLUS BC2 virtual shifter.** Nordic UART service `6e400001-b5a3-f393-e0a9-e50e24dcca9e`, notify `6e400003-...`; byte 6 = shift-up state,
  byte 7 = shift-down state (1-3 pressed, 0 released). Source:
  https://github.com/OpenBikeControl/bikecontrol/blob/gpl3/lib/bluetooth/devices/cycplus/cycplus_bc2.dart
- **Elite Square smart frame buttons.** Service `347b0001-7635-408b-8918-8ff3949ce592`, notify `347b0043-...`, a 4-byte button bitmask. Source:
  https://github.com/OpenBikeControl/bikecontrol/blob/gpl3/lib/bluetooth/devices/elite/elite_square.dart
- **Cheap BLE "media button" remotes.** These are HID-over-GATT devices (service `0x1812`). Windows takes over the HID service of a paired
  device and denies apps direct GATT access to it, so do not use bleak: pair the remote in Windows and read its presses as ordinary keyboard /
  media keys (volume up / down, next / previous, play). Sources: https://github.com/OpenBikeControl/bikecontrol/blob/main/README.md (supports
  them through the OS as media keys), https://devzone.nordicsemi.com/f/nordic-q-a/41530/characteristics-in-hid-service-access-denied-on-windows-app
- Not cheap: SRAM AXS (service `0xFE51`, its own bonding and crypto in BikeControl's `sram_axs_*` files).

---

## 15. Minimal recipe for the bridge (my own sketch from the facts above)

Checked: `pressed_buttons` was run (inline, nothing saved) against every example frame in section 7 plus made-up paddle frames in both
analogue layouts and a truncated frame, and gave the expected sets. NOT checked: anything that touches Bluetooth (`kind_of`, `start`), since
no hardware was involved.

```python
ZWIFT_COMPANY = 0x094A
ASYNC   = "00000002-19ca-4651-86e5-fa29dcdd09d1"   # notify
SYNC_RX = "00000003-19ca-4651-86e5-fa29dcdd09d1"   # write
SYNC_TX = "00000004-19ca-4651-86e5-fa29dcdd09d1"   # indicate
RIDE_ON = b"RideOn"

KIND = {0x09: "click_v1", 0x0A: "click_v2_right", 0x0B: "click_v2_left",
        0x02: "play_right", 0x03: "play_left", 0x0E: "play_fw2",
        0x08: "ride_left"}            # 0x07 = ride right: never connect

def kind_of(adv):                     # adv = bleak AdvertisementData
    md = adv.manufacturer_data.get(ZWIFT_COMPANY)
    return KIND.get(md[0]) if md else None

def varint(buf, i):
    value = shift = 0
    while True:
        b = buf[i]; i += 1
        value |= (b & 0x7F) << shift
        if b < 0x80:
            return value, i
        shift += 7

def fields(buf):                      # -> [(field, wire_type, value_or_bytes)]
    out, i = [], 0
    try:
        while i < len(buf):
            tag, i = varint(buf, i)
            f, wt = tag >> 3, tag & 7
            if wt == 0:
                v, i = varint(buf, i)
            elif wt == 2:
                n, i = varint(buf, i); v = bytes(buf[i:i + n]); i += n
            else:
                break
            out.append((f, wt, v))
    except IndexError:                # truncated frame: keep what parsed so far
        pass
    return out

def zigzag(n):
    return (n >> 1) ^ -(n & 1)

RIDE_BITS = {0x0001: "left", 0x0002: "up", 0x0004: "right", 0x0008: "down",
             0x0010: "a", 0x0020: "b", 0x0040: "y", 0x0080: "z",
             0x0100: "shift_up_l", 0x0200: "shift_down_l", 0x0400: "powerup_l", 0x0800: "onoff_l",
             0x1000: "shift_up_r", 0x2000: "shift_down_r", 0x4000: "powerup_r", 0x8000: "onoff_r"}

def pressed_buttons(frame):
    """Return a set of pressed button names, or None for a non-button frame."""
    t, body = frame[0], frame[1:]
    f = fields(body)
    ints = {n: v for n, wt, v in f if wt == 0}
    if t == 0x37:                                     # Click v1
        return {name for n, name in ((1, "plus"), (2, "minus")) if ints.get(n, 1) == 0}
    if t == 0x07:                                     # Play fw 1.x
        side = "r" if ints.get(1, 1) == 0 else "l"
        names = {2: "y_up", 3: "z_left", 4: "a_right", 5: "b_down", 6: "side", 7: "power"}
        out = {f"{name}_{side}" for n, name in names.items() if ints.get(n, 1) == 0}
        if abs(zigzag(ints.get(8, 0))) >= 90:
            out.add(f"paddle_{side}")
        return out
    if t == 0x23:                                     # Ride, Click v2, Play fw 2
        mask = ints.get(1, 0xFFFFFFFF)
        out = {name for bit, name in RIDE_BITS.items() if not mask & bit}
        for n, wt, v in f:                            # analogue paddles, field 3 (flat) or field 2 (nested)
            if wt != 2:
                continue
            entries = [v] if n == 3 else [x for m, w, x in fields(v) if w == 2] if n == 2 else []
            for e in entries:
                d = {m: x for m, w, x in fields(e) if w == 0}
                if abs(zigzag(d.get(2, 0))) >= 25 and d.get(1, 9) in (0, 1):
                    out.add("paddle_l" if d[1] == 0 else "paddle_r")
        return out
    return None                                       # 0x15 idle, 0x19 battery (field 2 = %), 0xFF vendor, ...

async def start(client, kind):                        # client = connected BleakClient
    await client.start_notify(ASYNC, on_async)
    await client.start_notify(SYNC_TX, on_sync_tx)    # frame starting b"RideOn" = handshake done / unlocked
    if kind.startswith("click_v2"):
        for msg in (RIDE_ON + b"\x02\x03", b"\x00\x08\x00", b"\x00\x08\x10"):
            await client.write_gatt_char(SYNC_RX, msg, response=False)
            await asyncio.sleep(0.1)
    else:
        await client.write_gatt_char(SYNC_RX, RIDE_ON, response=False)
```

Behaviour to build round it:
- Emit events on changes only; for the Click v2 merge the pressed sets of both pods.
- Click v2: connect both pods; map shifting to right-pod buttons; treat an `FF 03` frame from the left pod as "locked" and tell the rider to
  open Zwift once (or accept right-pod-only). Optionally: after 55 s without any frame from a pod write `b"\x18"` and reconnect when it advertises again.
- Ride: connect only the `0x08` advert. If the service is missing, the unit is on old firmware or is a locked V2.

---

## 16. Source list

- BikeControl / SwiftControl (Dart): https://github.com/OpenBikeControl/bikecontrol (redirect from https://github.com/jonasbark/swiftcontrol )
  - current: `lib/bluetooth/devices/zwift/` (constants.dart, zwift_device.dart, zwift_click.dart, zwift_play.dart, zwift_play_fw2.dart, zwift_ride.dart,
    zwift_clickv2.dart, zwift_clickv2_left_side.dart, zwift_clickv2_right_side.dart, zwift_unlock.dart, controller_keep_alive.dart, ride_controller_press.dart),
    `lib/bluetooth/devices/bluetooth_device.dart`, `lib/bluetooth/emulation/`, `prop_public/lib/protocol/zwift.pb.dart`, `zp.pb.dart`, CHANGELOG.md, TROUBLESHOOTING.md
  - GPL-3.0 era: tag `v3.0.3+26` (`lib/bluetooth/protocol/zwift.proto`, `zp.pbenum.dart`, `zp_vendor.pbenum.dart`, `lib/utils/crypto/*.dart`,
    `lib/bluetooth/devices/base_device.dart`, `zwift_clickv2.dart`, `zwift_ride.dart`, `lib/bluetooth/ble.dart`), commit 5a67f2ee, tag `gpl3`
  - issue 68 (Click v2): https://github.com/OpenBikeControl/bikecontrol/issues/68
  - blog: https://bikecontrol.app/blog/zwift-click-v2-with-other-trainer-apps/
- ajchellew/zwiftplay (Kotlin + C#): https://github.com/ajchellew/zwiftplay , PR 3: https://github.com/ajchellew/zwiftplay/pull/3
- Makinolo: https://www.makinolo.com/blog/2023/10/08/connecting-to-zwift-play-controllers/ ,
  https://www.makinolo.com/blog/2024/07/26/zwift-ride-protocol/ , https://www.makinolo.com/blog/2024/10/20/zwift-trainer-protocol/
- qdomyos-zwift (C++): https://github.com/cagnulein/qdomyos-zwift/blob/master/src/zwift_play/abstractZapDevice.h ,
  https://github.com/cagnulein/qdomyos-zwift/blob/master/src/zwift_play/zwiftclickremote.cpp ,
  https://github.com/cagnulein/qdomyos-zwift/blob/master/src/devices/bluetooth.cpp , https://github.com/cagnulein/qdomyos-zwift/pull/4743
- zwiftboard (Go): https://github.com/thomaschampagne/zwiftboard (AGENTS.md, internal/zwift/protocol.go, internal/ble/ble.go, internal/ble/unlock.go)
- Python: https://github.com/jat255/zwift_click_handling , https://github.com/thezenox/click2keyboard ,
  https://github.com/cmdl-dev/Zwift-Click-V2-Universal-PC-Controller , https://github.com/jimhoefnagels/ZwiftBridge ,
  https://github.com/greatericontop2/vshift , https://github.com/szebemate/mywhoosh-zwift-click-openbike-gateway ,
  https://github.com/zacharyedwardbull/pycycling
- MaximumTrainer PR: https://github.com/MaximumTrainer/MaximumTrainer_Redux/pull/307
- Libraries: https://cryptography.io/en/latest/hazmat/primitives/aead/ , https://cryptography.io/en/latest/hazmat/primitives/key-derivation-functions/ ,
  https://bleak.readthedocs.io/en/latest/backends/windows.html , https://github.com/hbldh/bleak/blob/develop/bleak/backends/winrt/client.py
- News: https://zwiftinsider.com/zwift-play-firmware-201/ , https://forums.zwift.com/t/zwift-ride-controllers-update/668930 ,
  https://forums.zwift.com/t/zwift-click-v2-firmware-release-notes/650169 (cited in issue 68; not opened by me)
