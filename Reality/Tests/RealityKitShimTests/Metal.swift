import Foundation
import Metal
import ObjectiveC

/// What Metal was asked for since the last look.
nonisolated(unsafe) var metalSaid: [(String, [NSNumber])] = []

func listenToMetal() {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let buffer = queue.makeCommandBuffer() else { return print("OWN no Metal") }
    let kind: AnyClass = object_getClass(buffer)!
    print("OWN listens to", NSStringFromClass(kind), device.name)
    func note(_ what: String) { if metalSaid.count < 4000 { metalSaid.append((what, Thread.callStackReturnAddresses)) } }
    typealias Make = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<AnyObject>?
    let make = NSSelectorFromString("renderCommandEncoderWithDescriptor:")
    if let method = class_getInstanceMethod(kind, make) {
        let old = unsafeBitCast(method_getImplementation(method), to: Make.self)
        let new: @convention(block) (AnyObject, AnyObject) -> Unmanaged<AnyObject>? = { me, what in
            if let pass = what as? MTLRenderPassDescriptor {
                let color = pass.colorAttachments[0], texture = color?.texture, depth = pass.depthAttachment.texture
                note("pass \(texture.map { "\($0.width)x\($0.height)s\($0.sampleCount)f\($0.pixelFormat.rawValue)" } ?? "-")\(depth.map { "d\($0.width)s\($0.sampleCount)" } ?? "") load\(color?.loadAction.rawValue ?? 9) store\(color?.storeAction.rawValue ?? 9)")
            }
            return old(me, make, what)
        }
        method_setImplementation(method, imp_implementationWithBlock(new))
    }
    typealias Plain = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
    for name in ["blitCommandEncoder", "computeCommandEncoder"] {
        let select = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(kind, select) else { continue }
        let old = unsafeBitCast(method_getImplementation(method), to: Plain.self)
        let new: @convention(block) (AnyObject) -> Unmanaged<AnyObject>? = { me in note(name); return old(me, select) }
        method_setImplementation(method, imp_implementationWithBlock(new))
    }
    typealias Commit = @convention(c) (AnyObject, Selector) -> Void
    let commit = NSSelectorFromString("commit")
    if let method = class_getInstanceMethod(kind, commit) {
        let old = unsafeBitCast(method_getImplementation(method), to: Commit.self)
        let new: @convention(block) (AnyObject) -> Void = { me in note("commit"); old(me, commit) }
        method_setImplementation(method, imp_implementationWithBlock(new))
    }
}

/// Where in which library.
func places(_ stack: [NSNumber]) -> String {
    stack.dropFirst(2).prefix(14).map { address in
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address.uintValue), &info) != 0, let base = info.dli_fbase, let file = info.dli_fname else { return "?" }
        let name = (String(cString: file) as NSString).lastPathComponent
        return "\(name)+0x\(String(address.uintValue - UInt(bitPattern: base), radix: 16))" + (name.hasPrefix("lib") ? "" : info.dli_sname.map { ":" + String(cString: $0).prefix(60) } ?? "")
    }.joined(separator: " < ")
}
