import Foundation
import CoreBluetooth
import NaviCore

/// 发现的 BLE 引航插头外设。
struct DiscoveredBLEPlug: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
}

/// 低功耗蓝牙（BLE）串口透传客户端：兼容国产引航插头 / 蓝牙罗经通用的 `0xFFE0/0xFFE1` 与 Nordic UART Service。
/// 通过 `AsyncStream<TransportEvent>` 接入既有 `LineFramer` -> `NMEA.parse` 管线。
@MainActor
final class BLEPilotSource: NSObject {
    static let serviceFFE0 = CBUUID(string: "FFE0")
    static let charFFE1 = CBUUID(string: "FFE1")
    static let serviceNUS = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    static let charNUSRx = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")
    static let charNUSTx = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var activePeripheral: CBPeripheral?
    private var txChar: CBCharacteristic?
    private var continuation: AsyncStream<TransportEvent>.Continuation?
    private var pendingConnectID: UUID?

    var onScanUpdate: (([DiscoveredBLEPlug]) -> Void)?
    var onStateMessage: ((String) -> Void)?
    private var discovered: [DiscoveredBLEPlug] = []

    func startScan() {
        discovered = []
        onScanUpdate?([])
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        }
        guard let c = central else { return }
        if c.state == .poweredOn {
            onStateMessage?("正在扫描 BLE 引航插头…")
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        } else {
            onStateMessage?(stateDescription(c.state))
        }
    }

    func stopScan() {
        central?.stopScan()
    }

    func connect(id: UUID) -> AsyncStream<TransportEvent> {
        stopScan()
        disconnect()
        let (stream, cont) = AsyncStream<TransportEvent>.makeStream()
        continuation = cont
        cont.yield(.connecting)
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        }
        if let p = peripherals[id], central?.state == .poweredOn {
            activePeripheral = p
            p.delegate = self
            central?.connect(p, options: nil)
        } else {
            pendingConnectID = id
        }
        return stream
    }

    func write(_ data: Data) {
        guard let p = activePeripheral, let ch = txChar else { return }
        let type: CBCharacteristicWriteType = ch.properties.contains(.write) ? .withResponse : .withoutResponse
        p.writeValue(data, for: ch, type: type)
    }

    func disconnect() {
        if let p = activePeripheral {
            central?.cancelPeripheralConnection(p)
        }
        activePeripheral = nil
        txChar = nil
        pendingConnectID = nil
        continuation?.finish()
        continuation = nil
    }

    private func stateDescription(_ st: CBManagerState) -> String {
        switch st {
        case .poweredOn: return "蓝牙已就绪"
        case .poweredOff: return "请在系统设置中打开蓝牙"
        case .unauthorized: return "未授予蓝牙权限，请到系统设置打开"
        case .unsupported: return "当前设备不支持低功耗蓝牙（BLE）"
        default: return "正在初始化蓝牙…"
        }
    }
}

extension BLEPilotSource: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        onStateMessage?(stateDescription(central.state))
        if central.state == .poweredOn {
            if let pid = pendingConnectID, let p = peripherals[pid] {
                pendingConnectID = nil
                activePeripheral = p
                p.delegate = self
                central.connect(p, options: nil)
            } else {
                central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            }
        } else if central.state == .unauthorized || central.state == .poweredOff {
            continuation?.yield(.disconnected(reason: stateDescription(central.state)))
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        guard let n = name, !n.isEmpty else { return }
        peripherals[peripheral.identifier] = peripheral
        let item = DiscoveredBLEPlug(id: peripheral.identifier, name: n, rssi: RSSI.intValue)
        if let idx = discovered.firstIndex(where: { $0.id == item.id }) {
            discovered[idx] = item
        } else {
            discovered.append(item)
        }
        discovered.sort { $0.rssi > $1.rssi }
        onScanUpdate?(discovered)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        continuation?.yield(.connected)
        peripheral.discoverServices([Self.serviceFFE0, Self.serviceNUS])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        continuation?.yield(.disconnected(reason: "BLE 连接失败：\(error?.localizedDescription ?? "未知原因")"))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        continuation?.yield(.disconnected(reason: "BLE 已断开\(error.map { "：\($0.localizedDescription)" } ?? "")"))
    }
}

extension BLEPilotSource: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for svc in peripheral.services ?? [] {
            peripheral.discoverCharacteristics([Self.charFFE1, Self.charNUSRx, Self.charNUSTx], for: svc)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for ch in service.characteristics ?? [] {
            if ch.uuid == Self.charFFE1 || ch.uuid == Self.charNUSRx {
                peripheral.setNotifyValue(true, for: ch)
                if ch.uuid == Self.charFFE1 && (ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse)) {
                    txChar = ch
                }
            }
            if ch.uuid == Self.charNUSTx {
                txChar = ch
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value, !data.isEmpty else { return }
        continuation?.yield(.data(Array(data)))
    }
}
