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
            let encoder = old(me, make, what)
            if let encoder { listen(to: encoder.takeUnretainedValue()) }
            encoderSaid.append(("pass", 0))
            return encoder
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

/// All an encoder was told, in numbers that don't hang on where things lie.
nonisolated(unsafe) var encoderSaid: [(String, UInt64)] = []
nonisolated(unsafe) var listened: Set<String> = []

func hashOf(_ bytes: UnsafeRawPointer, _ count: Int) -> UInt64 {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for word in UnsafeRawBufferPointer(start: bytes, count: count) { hash = (hash ^ UInt64(word)) &* 0x100_0000_01b3 }
    return hash
}

func listen(to encoder: AnyObject) {
    let kind: AnyClass = object_getClass(encoder)!
    guard listened.insert(NSStringFromClass(kind)).inserted else { return }
    print("OWN encoder", NSStringFromClass(kind))
    func hook(_ name: String, _ make: (Selector, IMP) -> Any) {
        let select = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(kind, select) else { return print("OWN has no", name) }
        method_setImplementation(method, imp_implementationWithBlock(make(select, method_getImplementation(method))))
    }
    func note(_ what: String, _ number: UInt64) { if encoderSaid.count < 20000 { encoderSaid.append((what, number)) } }
    func contents(_ buffer: AnyObject?, _ offset: Int) -> UInt64 {
        guard let buffer = buffer as? MTLBuffer else { return 0 }
        guard buffer.storageMode != .private else { return 1 }
        return hashOf(buffer.contents() + offset, max(0, min(256, buffer.length - offset)))
    }
    for stage in ["Vertex", "Fragment"] {
        hook("set\(stage)Buffer:offset:atIndex:") { select, imp in
            let old = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, AnyObject?, Int, Int) -> Void).self)
            let new: @convention(block) (AnyObject, AnyObject?, Int, Int) -> Void = { me, buffer, offset, index in note("\(stage) buffer \(index)", contents(buffer, offset)); old(me, select, buffer, offset, index) }
            return new
        }
        hook("set\(stage)Bytes:length:atIndex:") { select, imp in
            let old = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, UnsafeRawPointer, Int, Int) -> Void).self)
            let new: @convention(block) (AnyObject, UnsafeRawPointer, Int, Int) -> Void = { me, bytes, length, index in note("\(stage) bytes \(index)", hashOf(bytes, length)); old(me, select, bytes, length, index) }
            return new
        }
    }
    hook("setRenderPipelineState:") { select, imp in
        let old = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, AnyObject) -> Void).self)
        let new: @convention(block) (AnyObject, AnyObject) -> Void = { me, state in note("pipeline", UInt64(UInt(bitPattern: ObjectIdentifier(state)))); old(me, select, state) }
        return new
    }
    func indices(_ buffer: AnyObject?, _ offset: Int, _ count: Int, _ type: Int) -> UInt64 {
        guard let buffer = buffer as? MTLBuffer, buffer.storageMode != .private else { return 1 }
        return hashOf(buffer.contents() + offset, min(count * (type == 0 ? 2 : 4), buffer.length - offset)) &+ UInt64(count)
    }
    hook("drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:") { select, imp in
        let old = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, Int, Int, Int, AnyObject, Int) -> Void).self)
        let new: @convention(block) (AnyObject, Int, Int, Int, AnyObject, Int) -> Void = { me, kind, count, type, buffer, offset in note("draw", indices(buffer, offset, count, type)); old(me, select, kind, count, type, buffer, offset) }
        return new
    }
    hook("drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:") { select, imp in
        let old = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, Int, Int, Int, AnyObject, Int, Int) -> Void).self)
        let new: @convention(block) (AnyObject, Int, Int, Int, AnyObject, Int, Int) -> Void = { me, kind, count, type, buffer, offset, copies in note("draw copies", indices(buffer, offset, count, type) &+ UInt64(copies)); old(me, select, kind, count, type, buffer, offset, copies) }
        return new
    }
    hook("drawPrimitives:vertexStart:vertexCount:") { select, imp in
        let old = unsafeBitCast(imp, to: (@convention(c) (AnyObject, Selector, Int, Int, Int) -> Void).self)
        let new: @convention(block) (AnyObject, Int, Int, Int) -> Void = { me, kind, start, count in note("draw arrays", UInt64(count)); old(me, select, kind, start, count) }
        return new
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
