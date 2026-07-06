# Arboleaf Flutter BLE 🚀

[![Flutter](https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev/)
[![Bluetooth](https://img.shields.io/badge/Bluetooth-0082FC?style=for-the-badge&logo=bluetooth&logoColor=white)](https://pub.dev/packages/flutter_blue_plus)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=for-the-badge)](https://opensource.org/licenses/MIT)

A fully open-source, reverse-engineered Flutter implementation for seamlessly integrating **Arboleaf**, **Yolanda**, and **Qingniu** Bluetooth Smart Body Scales and Blood Pressure Monitors into your custom applications.

This project completely bypasses the official SDK, allowing you to intercept, decode, and utilize raw health data directly from the Bluetooth hardware using `flutter_blue_plus`.

---

## 🌟 Features

- **Universal Parser:** Handles both Body Scales (<15-byte packets) and Blood Pressure Monitors (17-byte packets) simultaneously.
- **Smart Background Auto-Connect:** Emulates the official app's behavior. Pair the device once, and the app will persistently listen and auto-connect to the hardware whenever it wakes up.
- **Hidden Device Discovery:** Arboleaf devices often broadcast empty names to save battery. Our scanner utilizes proprietary Service UUID filtering (`FFC0`, `FFE0`, `FFF0`) to reliably find them.
- **Automated Handshake Protocol:** Automatically responds to the secret `0x12` request with the required `0x13` Time-Sync packet to unlock data streaming.

---

## 🛠️ Installation & Usage

1. **Clone the repository:**
   ```bash
   git clone https://github.com/kishyassin/arboleaf-flutter-ble.git
   cd arboleaf-flutter-ble
   ```
2. **Install dependencies:**
   ```bash
   flutter pub get
   ```
3. **Run the app:**
   ```bash
   flutter run
   ```

*(Ensure you test on a physical Android or iOS device, as Bluetooth is not supported on emulators).*

---

## 📖 Protocol Documentation

We spent hours analyzing raw `btsnoop_hci` logs to crack this protocol. Here is the magic behind the scenes:

### 1. The Handshake (`0x13` Time-Sync)
Arboleaf hardware will flat-out refuse to stream data until it receives a time-sync.
When connected, the device spontaneously sends a `0x12` payload. You must instantly respond with a 14-byte `0x13` packet containing the current system time and a calculated checksum:
```dart
// [0x13, Length, YY, MM, DD, HH, MM, SS, 255, 255, 255, 4, 255, Checksum]
List<int> cfg = [19, 14, yy, mm, dd, hh, min, sec, 255, 255, 255, 4, 255, 0];
```

### 2. Blood Pressure Monitor Decryption
Measurement packets use OpCode `0x10`. Blood pressure packets are exactly **17 bytes**:
- **Systolic:** Byte 11
- **Diastolic:** Byte 12
- **Heart Rate:** Byte 13
> **Important:** BP monitors require a `0x1F` ACK payload (`[31, 4, 16, 51]`) to clear the reading from the LCD screen!

### 3. Body Scale Decryption
Scale packets are **10 or 11 bytes**:
- **Weight:** Raw 16-bit integer at Bytes 3 & 4. Shift byte 3 left by 8, OR with byte 4, and divide by 100 to get kg.

---

## 🤝 Contributing
Contributions, pull requests, and bug reports are welcome! If you have a different Arboleaf device model and have successfully sniffed its packet structure, feel free to submit a PR to expand the universal parser.

## 📄 License
This project is licensed under the MIT License - see the LICENSE file for details.
