#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// A run of a mesh's bytes on the GPU, sent again when they change.
private final class GLBytes {
    let object = GLObject(.buffer)
    private var version: UInt64 = 0

    /// Binds it, with the bytes as they now are.
    static func bind(_ bytes: MeshBytes, to target: GLenum) {
        let held = bytes.backing as? GLBytes
        let mine = held.flatMap { $0.object.isLost ? nil : $0 } ?? GLBytes()
        bytes.backing = mine
        glBindBuffer(target, mine.object.name)
        guard mine.version != bytes.version else { return }
        glBufferData(target, GLsizeiptr(bytes.count), bytes.bytes.baseAddress, gl(mine.version == 0 ? GL_STATIC_DRAW : GL_DYNAMIC_DRAW))
        mine.version = bytes.version
    }

    static func isCurrent(_ bytes: MeshBytes) -> Bool {
        guard let mine = bytes.backing as? GLBytes else { return false }
        return !mine.object.isLost && mine.version == bytes.version
    }
}

/// A mesh's vertex array: its buffers, and how each value is read from them.
final class GLMesh {
    private let array = GLObject(.vertexArray)

    /// Binds the mesh, ready to draw.
    static func bind(_ mesh: LowLevelMesh) {
        if let mine = mesh.backing as? GLMesh, !mine.array.isLost {
            glBindVertexArray(mine.array.name)
            // The array's own index buffer is bound with it, the others not.
            for bytes in mesh.vertexBuffers where !GLBytes.isCurrent(bytes) { GLBytes.bind(bytes, to: gl(GL_ARRAY_BUFFER)) }
            if !GLBytes.isCurrent(mesh.indices) { GLBytes.bind(mesh.indices, to: gl(GL_ELEMENT_ARRAY_BUFFER)) }
            return
        }
        let mine = GLMesh()
        mesh.backing = mine
        glBindVertexArray(mine.array.name)
        let attributes = mesh.descriptor.vertexAttributes
        for attribute in attributes {
            guard let location = attribute.semantic.location else { continue }
            mine.read(attribute, of: mesh, at: location)
        }
        // A mesh without these has its positions read for them, as on Apple.
        if let position = attributes.first(where: { $0.semantic == .position }) {
            for semantic in [LowLevelMesh.VertexSemantic.normal, .bitangent, .tangent, .uv0, .uv1] where !attributes.contains(where: { $0.semantic == semantic }) {
                if let location = semantic.location { mine.read(position, of: mesh, at: location) }
            }
        }
        GLBytes.bind(mesh.indices, to: gl(GL_ELEMENT_ARRAY_BUFFER))
    }

    private func read(_ attribute: LowLevelMesh.Attribute, of mesh: LowLevelMesh, at location: GLuint) {
        guard let format = attribute.format.gl else { return }
        let layout = mesh.descriptor.vertexLayouts[attribute.layoutIndex]
        GLBytes.bind(mesh.vertexBuffers[layout.bufferIndex], to: gl(GL_ARRAY_BUFFER))
        glEnableVertexAttribArray(location)
        glVertexAttribPointer(
            location, format.size, gl(format.type), GLboolean(format.isNormalized ? 1 : 0),
            GLsizei(layout.bufferStride), UnsafeRawPointer(bitPattern: layout.bufferOffset + attribute.offset)
        )
    }
}

extension LowLevelMesh.VertexSemantic {
    /// Where a shader reads it. Nil for what none does. The game's own don't
    /// read a mesh's tangents, on Apple either, but plain materials do.
    var location: GLuint? {
        let location: Shaders.Location? = switch self {
        case .position: .position
        case .normal: .normal
        case .bitangent: .bitangent
        case .tangent: .tangent
        case .color: .color
        case .uv0: .uv0
        case .uv1: .uv1
        case .uv2: .uv2
        case .uv3, .uv4, .uv5, .uv6, .uv7, .unspecified: nil
        }
        return location?.rawValue
    }
}

extension MTLVertexFormat {
    /// How GL reads it. A shader's values are all floats, so whole numbers
    /// arrive as floats of the same size, as they do on Apple.
    var gl: (size: GLint, type: Int32, isNormalized: Bool)? {
        switch self {
        case .invalid: nil
        case .uchar2: (2, GL_UNSIGNED_BYTE, false)
        case .uchar3: (3, GL_UNSIGNED_BYTE, false)
        case .uchar4: (4, GL_UNSIGNED_BYTE, false)
        case .char2: (2, GL_BYTE, false)
        case .char3: (3, GL_BYTE, false)
        case .char4: (4, GL_BYTE, false)
        case .uchar2Normalized: (2, GL_UNSIGNED_BYTE, true)
        case .uchar3Normalized: (3, GL_UNSIGNED_BYTE, true)
        case .uchar4Normalized: (4, GL_UNSIGNED_BYTE, true)
        case .char2Normalized: (2, GL_BYTE, true)
        case .char3Normalized: (3, GL_BYTE, true)
        case .char4Normalized: (4, GL_BYTE, true)
        case .ushort2: (2, GL_UNSIGNED_SHORT, false)
        case .ushort3: (3, GL_UNSIGNED_SHORT, false)
        case .ushort4: (4, GL_UNSIGNED_SHORT, false)
        case .short2: (2, GL_SHORT, false)
        case .short3: (3, GL_SHORT, false)
        case .short4: (4, GL_SHORT, false)
        case .ushort2Normalized: (2, GL_UNSIGNED_SHORT, true)
        case .ushort3Normalized: (3, GL_UNSIGNED_SHORT, true)
        case .ushort4Normalized: (4, GL_UNSIGNED_SHORT, true)
        case .short2Normalized: (2, GL_SHORT, true)
        case .short3Normalized: (3, GL_SHORT, true)
        case .short4Normalized: (4, GL_SHORT, true)
        case .half2: (2, GL_HALF_FLOAT, false)
        case .half3: (3, GL_HALF_FLOAT, false)
        case .half4: (4, GL_HALF_FLOAT, false)
        case .float: (1, GL_FLOAT, false)
        case .float2: (2, GL_FLOAT, false)
        case .float3: (3, GL_FLOAT, false)
        case .float4: (4, GL_FLOAT, false)
        case .int: (1, GL_INT, false)
        case .int2: (2, GL_INT, false)
        case .int3: (3, GL_INT, false)
        case .int4: (4, GL_INT, false)
        case .uint: (1, GL_UNSIGNED_INT, false)
        case .uint2: (2, GL_UNSIGNED_INT, false)
        case .uint3: (3, GL_UNSIGNED_INT, false)
        case .uint4: (4, GL_UNSIGNED_INT, false)
        case .int1010102Normalized: (4, GL_INT_2_10_10_10_REV, true)
        case .uint1010102Normalized: (4, GL_UNSIGNED_INT_2_10_10_10_REV, true)
        }
    }
}

extension MTLPrimitiveType {
    var gl: Int32 {
        switch self {
        case .point: GL_POINTS
        case .line: GL_LINES
        case .lineStrip: GL_LINE_STRIP
        case .triangle: GL_TRIANGLES
        case .triangleStrip: GL_TRIANGLE_STRIP
        }
    }
}
#endif
