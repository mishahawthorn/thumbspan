import Foundation
import IOKit

/// The trackpad's haptic actuator, through private MultitouchSupport.framework entry points
/// loaded at run time. Undocumented: the signatures are the ones that work on macOS 27.2.1 and
/// can change in any release. If a symbol is missing, haptics fall back to the public API.
enum MT {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)

    private static func sym<T>(_ name: String, _: T.Type) -> T? {
        guard let handle, let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    static let actuatorCreate = sym("MTActuatorCreateFromDeviceID", (@convention(c) (UInt64) -> Unmanaged<CFTypeRef>?).self)
    static let actuatorOpen = sym("MTActuatorOpen", (@convention(c) (CFTypeRef) -> Int32).self)
    static let actuatorClose = sym("MTActuatorClose", (@convention(c) (CFTypeRef) -> Int32).self)
    static let actuatorActuate = sym("MTActuatorActuate", (@convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32).self)
}

/// Built-in multitouch devices as listed in the IORegistry (AppleMultitouchDevice).
struct MultitouchDevice {
    let id: UInt64
    let product: String
    let builtIn: Bool
    let actuationSupported: Bool

    static func all() -> [MultitouchDevice] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }
        var result: [MultitouchDevice] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let d = props?.takeRetainedValue() as? [String: Any],
               let id = (d["Multitouch ID"] as? NSNumber)?.uint64Value {
                result.append(MultitouchDevice(
                    id: id,
                    product: d["Product"] as? String ?? "?",
                    builtIn: (d["MT Built-In"] as? NSNumber)?.boolValue ?? false,
                    actuationSupported: (d["ActuationSupported"] as? NSNumber)?.boolValue ?? false
                ))
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return result
    }
}
