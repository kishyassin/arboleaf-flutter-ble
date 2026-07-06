import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  FlutterBluePlus.setLogLevel(LogLevel.verbose, color: true);
  runApp(const ArboleafApp());
}

class ArboleafApp extends StatelessWidget {
  const ArboleafApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Arboleaf Raw BLE',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const RawScannerScreen(),
    );
  }
}

class RawScannerScreen extends StatefulWidget {
  const RawScannerScreen({super.key});

  @override
  State<RawScannerScreen> createState() => _RawScannerScreenState();
}

class _RawScannerScreenState extends State<RawScannerScreen> {
  List<ScanResult> _scanResults = [];
  bool _isScanning = false;
  List<String> logs = [];
  String _latestBloodPressure = "Waiting...";
  String _latestWeight = "Waiting...";

  @override
  void initState() {
    super.initState();
    _requestPermissions();
    _loadSavedDevicesAndAutoConnect();
    
    FlutterBluePlus.scanResults.listen((results) {
      setState(() {
        _scanResults = results; // Filtering is handled in UI
      });
    });
    FlutterBluePlus.isScanning.listen((state) {
      setState(() {
        _isScanning = state;
      });
    });
  }

  void _log(String message) {
    setState(() {
      logs.insert(0, message);
    });
  }

  Future<void> _requestPermissions() async {
    Map<Permission, PermissionStatus> statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();

    if (statuses.values.every((status) => status.isGranted)) {
      _log("Permissions granted. Ready to scan.");
    } else {
      _log("Permissions denied.");
    }
  }
  
  Future<void> _loadSavedDevicesAndAutoConnect() async {
    final prefs = await SharedPreferences.getInstance();
    List<String> savedIds = prefs.getStringList('saved_devices') ?? [];
    
    if (savedIds.isEmpty) {
      _log("No saved devices for Auto-Connect.");
      return;
    }

    for (String id in savedIds) {
      _log("Auto-connecting to saved device: $id");
      BluetoothDevice device = BluetoothDevice.fromId(id);
      
      // Listen for background connections
      device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.connected) {
           _log("Saved device $id woke up & connected!");
           _discoverServices(device);
        }
      });
      
      try {
        await device.connect(autoConnect: true, license: License.free);
      } catch (e) {
        _log("Auto-connect failed for $id: $e");
      }
    }
  }

  Future<void> _saveDevice(String id) async {
    final prefs = await SharedPreferences.getInstance();
    List<String> savedIds = prefs.getStringList('saved_devices') ?? [];
    if (!savedIds.contains(id)) {
      savedIds.add(id);
      await prefs.setStringList('saved_devices', savedIds);
      _log("Device $id saved for future Auto-Connect.");
    }
  }

  Future<void> _startScan() async {
    try {
      _log("Starting scan for Arboleaf devices...");
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));
    } catch (e) {
      _log("Scan Error: $e");
    }
  }

  Future<void> _connectToDevice(BluetoothDevice device) async {
    _log("Connecting manually to ${device.advName}...");
    try {
      await device.connect(license: License.free);
      _log("Connected to ${device.remoteId}");
      await _saveDevice(device.remoteId.toString());
      _discoverServices(device);
    } catch (e) {
      _log("Connect Error: $e");
    }
  }

  Future<void> _discoverServices(BluetoothDevice device) async {
    _log("Discovering services...");
    List<BluetoothService> services = await device.discoverServices();
    
    BluetoothCharacteristic? writeConfigChr;
    
    for (var service in services) {
      for (var characteristic in service.characteristics) {
        if (characteristic.properties.write || characteristic.properties.writeWithoutResponse) {
          if (writeConfigChr == null) {
            writeConfigChr = characteristic;
          }
        }
      }

      for (var characteristic in service.characteristics) {
        if (characteristic.properties.notify || characteristic.properties.indicate) {
          await characteristic.setNotifyValue(true);
          characteristic.onValueReceived.listen((value) {
            _log("DATA [${characteristic.uuid}]: $value");
            
            // Handshake Request (18 -> 0x12)
            if (value.isNotEmpty && value[0] == 18) {
              _log("Handshake 0x12 received, sending Time Sync...");
              _sendHandshakeResponse(writeConfigChr);
            }
            
            // Measurement Packet (16 -> 0x10)
            if (value.isNotEmpty && value[0] == 16) {
              if (value.length >= 15) {
                // Blood Pressure Packet
                int sys = value[11];
                int dia = value[12];
                int hr = value[13];
                
                setState(() {
                  _latestBloodPressure = "SYS: $sys | DIA: $dia | HR: $hr";
                });
                
                _log("🎉 BP MEASUREMENT: Systolic $sys, Diastolic $dia, Heart Rate $hr");
                _acknowledgeMeasurement(writeConfigChr);
                
              } else if (value.length >= 10) {
                // Body Scale Packet
                int rawWeight = (value[3] << 8) | value[4];
                double weightKg = rawWeight / 100.0;
                
                setState(() {
                  _latestWeight = "${weightKg.toStringAsFixed(2)} kg";
                });
                
                _log("🎉 WEIGHT MEASUREMENT: $weightKg kg");
              }
            }
          });
          _log("Subscribed to ${characteristic.uuid}");
        }
      }
    }
  }

  int _calculateChecksum(List<int> bytes) {
    int sum = 0;
    for (int i = 0; i < bytes.length - 1; i++) {
      sum = (sum + bytes[i]) & 0xFF;
    }
    return sum;
  }

  void _sendHandshakeResponse(BluetoothCharacteristic? writeConfig) async {
    if (writeConfig == null) return;
    try {
      DateTime now = DateTime.now();
      List<int> cfg = [
        19, 14, now.year % 100, now.month, now.day, now.hour, now.minute, now.second, 255, 255, 255, 4, 255, 0
      ];
      cfg[13] = _calculateChecksum(cfg);
      
      await writeConfig.write(cfg, withoutResponse: writeConfig.properties.writeWithoutResponse);
      _log("Sent Blood Pressure Handshake!");
    } catch (e) {
      _log("Handshake Error: $e");
    }
  }
  
  void _acknowledgeMeasurement(BluetoothCharacteristic? writeConfig) async {
    if (writeConfig == null) return;
    try {
      List<int> ack = [31, 4, 16, 51];
      await writeConfig.write(ack, withoutResponse: writeConfig.properties.writeWithoutResponse);
      _log("Sent Measurement ACK");
    } catch (e) {
      _log("ACK Error: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Arboleaf Universal Sniffer'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(color: Colors.redAccent),
                    ),
                    child: Column(
                      children: [
                        const Text("BLOOD PRESSURE", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 10, color: Colors.red)),
                        const SizedBox(height: 10),
                        Text(
                          _latestBloodPressure,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      color: Colors.green.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(color: Colors.green),
                    ),
                    child: Column(
                      children: [
                        const Text("BODY SCALE", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 10, color: Colors.green)),
                        const SizedBox(height: 10),
                        Text(
                          _latestWeight,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: ElevatedButton(
              onPressed: _isScanning ? FlutterBluePlus.stopScan : _startScan,
              child: Text(_isScanning ? 'Stop Scan' : 'Start Scan'),
            ),
          ),
          Expanded(
            flex: 2,
            child: ListView.builder(
              itemCount: _scanResults.length,
              itemBuilder: (context, index) {
                final r = _scanResults[index];
                final name = r.device.advName;
                
                // Smart Filter
                bool isArboleaf = false;
                if (name.toLowerCase().contains("arboleaf") || 
                    name.toLowerCase().contains("cs") || 
                    name.toLowerCase().contains("qn")) {
                  isArboleaf = true;
                }
                for (var uuid in r.advertisementData.serviceUuids) {
                  String uuidStr = uuid.toString().toUpperCase();
                  if (uuidStr.contains("FFC0") || uuidStr.contains("FFE0") || uuidStr.contains("FFF0")) {
                    isArboleaf = true;
                  }
                }
                
                if (!isArboleaf) {
                  return const SizedBox.shrink();
                }
                
                String displayName = name.isNotEmpty ? name : "Arboleaf Device (Hidden Name)";
                
                return ListTile(
                  title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text("ID: ${r.device.remoteId}"),
                  trailing: ElevatedButton(
                    onPressed: () => _connectToDevice(r.device),
                    child: const Text('Connect'),
                  ),
                );
              },
            ),
          ),
          const Divider(),
          const Text("Sniffer Logs", style: TextStyle(fontWeight: FontWeight.bold)),
          Expanded(
            flex: 3,
            child: ListView.builder(
              itemCount: logs.length,
              itemBuilder: (context, index) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 2.0),
                  child: Text(
                    logs[index],
                    style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                  ),
                );
              },
            ),
          )
        ],
      ),
    );
  }
}
