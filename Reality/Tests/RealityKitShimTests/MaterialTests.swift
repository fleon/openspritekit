@testable import RealityKitShim
import SpriteKitShim
import Testing

/// Shaders read out of a game's files, textures, and what a material comes to.
struct MaterialTests {
    private let file = """
    #define TWICE(x) ((x) * 2.0)
    const float edge = 0.5; // void hidden() {}
    /* void hiddenToo() { discard; } */
    struct Pair { float a; float b; };
    float shared_part(vec2 uv) {
        return TWICE(uv.x) * edge;
    }
    void cut() { if (shared_part(geometry_uv0()) > 1.0) { discard_fragment(); } }
    #pragma sampler custom nearest repeat // as it comes
    void plain(void) { surface_set_base_color(half3(shared_part(vec2(0.0)))); }
    #pragma sampler custom linear mip_linear max_anisotropy(4)
    void
    other() { cut(); }
    void withParameter(float x) {}
    """

    private func function(_ name: String) throws -> SurfaceFunction { try #require(try RuntimeLibrary([file]).function(named: name)) }

    @Test func findsTheShadersInAFile() throws {
        #expect(try RuntimeLibrary([file]).functionNames == ["cut", "other", "plain"])
        #expect(throws: MTLLibraryError.self) { try RuntimeLibrary([file, "void plain() {}"]) }
        #expect(throws: CustomMaterialError.self) { try CustomMaterial(surfaceShader: .init(named: "hidden", in: RuntimeLibrary([file])), lightingModel: .lit) }
        // Made again, it is the same shader, and so the same program.
        #expect(try function("cut") === function("cut"))
    }

    @Test func aShaderHasOnlyWhatItComesTo() throws {
        let plain = try function("plain"), other = try function("other")
        #expect(!plain.discards && !plain.words.contains("geometry_uv0"))
        #expect(plain.source.contains("shared_part") && plain.source.contains("#define TWICE") && !plain.source.contains("void cut"))
        // By way of another.
        #expect(other.discards && other.words.contains("geometry_uv0") && !other.source.contains("void plain"))
        // Every line stays where it was, for the errors a driver prints.
        for function in [plain, other] { #expect(function.source.split(separator: "\n", omittingEmptySubsequences: false).count == file.split(separator: "\n", omittingEmptySubsequences: false).count) }
    }

    /// Apple's answers.
    @Test func anOpacityIsKept() throws {
        let library = try RuntimeLibrary(["void shown() {}"])
        let shader = CustomMaterial.SurfaceShader(named: "shown", in: library)
        func white(_ alpha: Double) -> SKColor { SKColor(red: 1, green: 1, blue: 1, alpha: alpha) }
        func scale(_ material: CustomMaterial) -> Float? { material.blending.opacity?.scale }
        var own = try CustomMaterial(surfaceShader: shader, lightingModel: .lit)
        own.baseColor.tint = white(0.5)
        own.blending = .transparent(opacity: 0.4)
        #expect(scale(own) == 0.5 && own._surface.opacity == 0.2 && own._surface.isBlended)
        own.blending = .opaque
        #expect(own.blending == .opaque && own._surface.opacity == 0.2 && !own._surface.isBlended)
        own.opacityThreshold = 0.3
        own.opacityThreshold = nil
        #expect(own.opacityThreshold == 0.3)

        var plain = PhysicallyBasedMaterial()
        plain.baseColor.tint = white(0.5)
        plain.blending = .transparent(opacity: 0.4)
        plain.opacityThreshold = 0.2
        var copy = try CustomMaterial(from: plain, surfaceShader: shader)
        #expect(scale(copy) == 0.5 && copy._surface.opacity == 0.2 && copy.opacityThreshold == 0.2)
        copy.baseColor.tint = white(1)
        #expect(scale(copy) == 1 && copy._surface.opacity == 0.4)

        var unlit = UnlitMaterial(color: white(0.5))
        unlit.blending = .transparent(opacity: 0.4)
        unlit.opacityThreshold = 0.2
        let bare = try CustomMaterial(from: unlit, surfaceShader: shader)
        #expect(scale(bare) == 0.5 && bare._surface.opacity == 0.25 && bare.opacityThreshold == 0)
        let simple = try CustomMaterial(from: SimpleMaterial(color: white(0.5), isMetallic: false), surfaceShader: shader)
        #expect(scale(simple) == 0.5 && simple._surface.opacity == 0.5)
    }

    /// What editors, checkers and other games write.
    @Test func readsFilesAsTheyCome() throws {
        let file = "\u{FEFF}" + """
        #version 300 es
        #define SMALL 1 /* begins here
           and ends here */
        void first() {}
        #if SMALL
        void twice() { surface_set_opacity(0.5); }
        #else
        void twice() {}
        #endif
        void split() {
        #ifdef LARGE
            if (true) {
        #else
            {
        #endif
            }
        }
        #if SMALL
        void head() {
        #else
        void head() { int more;
        #endif
        }
        #pragma sampler custom linear /* smooth */ repeat
        #define saturate(v) \\
            clamp(v, 0.0, 1.0)
        void last() { discard_fragment(); }
        """
        let library = try RuntimeLibrary([file])
        #expect(library.functionNames == ["first", "head", "last", "split", "twice"])
        let last = try #require(library.function(named: "last"))
        #expect(last.samplers[.custom] == SamplerSettings(mipFilter: .notMipmapped) && last.ownNames.isSuperset(of: ["SMALL", "saturate", "split"]))
        for name in library.functionNames {
            let source = try #require(library.function(named: name)).source
            #expect(!source.contains("#version") && source.components(separatedBy: "#if").count == source.components(separatedBy: "#endif").count)
            // Every line says which of the file's it is.
            let lines = file.components(separatedBy: "\n")
            var number = 1
            for line in source.components(separatedBy: "\n") {
                if line.hasPrefix("#line ") {
                    number = try #require(Int(line.dropFirst(6)))
                } else if !line.hasPrefix("#undef ") {
                    #expect(line.isEmpty || lines[number - 1].contains(line))
                    number += 1
                }
            }
            #expect(number == lines.count + 1)
        }
        #expect(throws: MTLLibraryError.self) { try RuntimeLibrary(["void a() {}\nvoid a() {}"]) }
        // Old ones kept by, and one for each of two `#if`s.
        for kept in ["#if 0\nvoid a() {}\n#endif\nvoid a() {}", "#ifdef X\nvoid a() {}\n#endif\n#ifndef X\nvoid a() {}\n#endif",
                     "#if 0\nit's } broken {{ (\n#ifdef X\n#else\n#endif\n#else\nvoid a() {}\n#endif",
                     "#if !0\nvoid a() {}\n#endif", "#if (0)\nvoid b() {}\n#endif\nvoid a() {}"] {
            #expect(try RuntimeLibrary([kept]).functionNames == ["a"], "\(kept)")
        }
    }

    @Test func aPragmaSaysHowATextureIsRead() throws {
        #expect(try function("cut").samplers.isEmpty)
        #expect(try function("plain").samplers[.custom] == SamplerSettings(minFilter: .nearest, magFilter: .nearest, mipFilter: .notMipmapped))
        #expect(try function("other").samplers[.custom] == SamplerSettings(sAddressMode: .clampToEdge, tAddressMode: .clampToEdge, maxAnisotropy: 4))
        for line in ["#pragma sampler", "#pragma sampler colour linear", "#pragma sampler custom smooth", "#pragma sampler custom max_anisotropy(99)"] {
            #expect(throws: MTLLibraryError.self) { try RuntimeLibrary([line + "\nvoid a() {}"]) }
        }
    }

    @Test func whatIsLeftOutSaysNothing() throws {
        let library = try RuntimeLibrary(["#if 0\n#pragma sampler custom nearest\n#define saturate(x) x\n#endif\nvoid a() {}"])
        let function = try #require(library.function(named: "a"))
        #expect(function.samplers.isEmpty && function.ownNames == ["a"])
        #expect(!function.source.contains("#undef"))
    }

    @MainActor @Test func refusesTexturesThatCannotBe() {
        for descriptor in [
            LowLevelTexture.Descriptor(), .init(pixelFormat: .rgba8Unorm, width: 0, height: 4), .init(pixelFormat: .stencil8, width: 4, height: 4),
            .init(pixelFormat: .rgba8Unorm, width: 4, height: 2, mipmapLevelCount: 4), .init(pixelFormat: .rgba8Unorm, width: 4, height: 4, arrayLength: 2),
        ] { #expect(throws: (any Error).self) { try LowLevelTexture(descriptor: descriptor) } }
    }

    @Test func smallerLevelsAreReadBetweenTexels() throws {
        func made(_ width: Int, _ format: MTLPixelFormat, _ texels: [UInt8]) throws -> [UInt8] {
            let texture = TextureStorage(width: width, height: 1, levels: 2, format: try #require(TexelFormat(format)), pixelFormat: format, usage: [], swizzle: nil)
            texture.write(texels, bytesPerRow: texels.count, MTLSize(width: width, height: 1, depth: 1), at: MTLOrigin(), level: 0)
            texture.fillSmallerLevels()
            return texture.levels[1].bytes
        }
        // Five texels to two: at 1.25 and 3.75 from the edge.
        #expect(try made(5, .r8Unorm, [0, 40, 80, 120, 200]) == [30, 140])
        // sRGB's meet in linear light: half of white is 188, not 128.
        #expect(try made(2, .rgba8Unorm_srgb, [0, 0, 0, 0, 255, 255, 255, 255]) == [188, 188, 188, 128])
    }

    @MainActor @Test func aThresholdCutsAndABlendDoesNot() throws {
        let texture = try TextureResource(from: LowLevelTexture(descriptor: .init(pixelFormat: .rgba8Unorm, width: 2, height: 2)))
        var material = PhysicallyBasedMaterial()
        #expect(material._surface.isPlain && !material._surface.isCutOut)
        material.opacityThreshold = 0.5
        #expect(material._surface.isPlain)
        // What hasn't an alpha isn't cut.
        material.roughness.texture = .init(texture)
        #expect(!material._surface.isCutOut && !material._surface.hasHoles)
        material.baseColor.texture = .init(texture)
        material.blending = .transparent(opacity: 0.4)
        #expect(material._surface.isCutOut && material._surface.hasHoles && !material._surface.isBlended && material._surface.castsShadow)
        material.opacityThreshold = nil
        #expect(material._surface.isBlended && !material._surface.castsShadow)
        // Under its threshold all over it doesn't show, and still casts.
        var gone = PhysicallyBasedMaterial()
        gone.opacityThreshold = 0.5
        gone.blending = .transparent(opacity: 0.2)
        #expect(!gone._surface.isGone && gone._surface.castsShadow)
        gone.blending = .transparent(opacity: 0.0)
        #expect(gone._surface.isGone)
    }

    /// As measured of Apple's: a modifier makes any surface the game's own.
    @MainActor @Test func aModifierMakesASurfaceTheGamesOwn() throws {
        let library = try RuntimeLibrary(["void own() { surface_set_opacity(0.5); }\nvoid cut() { discard; }\nvoid lift() {}\nvoid sway() { uniforms_time(); }"])
        let lift = CustomMaterial.GeometryModifier(named: "lift", in: library), sway = CustomMaterial.GeometryModifier(named: "sway", in: library)
        var plain = PhysicallyBasedMaterial()
        plain.emissiveIntensity = 7
        plain.emissiveColor = .init(color: .red)
        plain.readsDepth = false
        plain.faceCulling = .none
        plain.blending = .transparent(opacity: 0.4)
        var moved = try CustomMaterial(from: plain, geometryModifier: lift)._surface
        #expect(moved.modifier?.name == "lift" && moved.function == nil && moved.isOwn && !moved.isPlain && moved.shading == .lit)
        #expect(!moved.readsDepth && moved.culling == .none && moved.opacity == 0.4 && moved.emissive == PhysicallyBasedMaterial.EmissiveColor(color: .red).linear)
        // Seen through it still casts, and casts whole.
        #expect(moved.isBlended && moved.castsShadow && !moved.hasHoles && !plain._surface.castsShadow)
        plain.opacityThreshold = 0.5
        moved = try CustomMaterial(from: plain, geometryModifier: lift)._surface
        #expect(moved.hasHoles && !moved.isCutOut && !moved.isGone)

        let unlit = try CustomMaterial(from: UnlitMaterial(color: .red), geometryModifier: sway)
        #expect(unlit.lightingModel == .unlit && !unlit._surface.castsShadow && unlit._surface.readsTime)
        #expect(try !CustomMaterial(from: UnlitMaterial(color: .red), geometryModifier: lift)._surface.readsTime)

        // A shader of the game's own stays, and its modifier goes with it only
        // if it is given again.
        let own = try CustomMaterial(surfaceShader: .init(named: "own", in: library), geometryModifier: sway, lightingModel: .lit)
        #expect(own._surface.modifier?.name == "sway")
        let changed = try CustomMaterial(from: own, geometryModifier: lift)._surface
        #expect(changed.function?.name == "own" && changed.modifier?.name == "lift")
        let still = try CustomMaterial(from: own, surfaceShader: .init(named: "cut", in: library))._surface
        #expect(still.function?.name == "cut" && still.modifier == nil && still.hasHoles)
    }

    @Test func aModifierThereIsntThrows() throws {
        let library = try RuntimeLibrary(["void own() {}"]), none = CustomMaterial.GeometryModifier(named: "none", in: library)
        func thrown(_ make: () throws -> CustomMaterial) -> CustomMaterialError? {
            do { _ = try make() } catch { return error as? CustomMaterialError }
            return nil
        }
        #expect(thrown { try CustomMaterial(from: SimpleMaterial(), geometryModifier: none) } == .geometryModifierFunctionNotFound)
        #expect(thrown { try CustomMaterial(surfaceShader: .init(named: "own", in: library), geometryModifier: none, lightingModel: .lit) } == .geometryModifierFunctionNotFound)
        #expect(thrown { try CustomMaterial(surfaceShader: .init(named: "none", in: library), geometryModifier: none, lightingModel: .lit) } == .surfaceShaderFunctionNotFound)
    }

    @MainActor @Test func anotherTextureInItsPlaceIsReadAsItIs() throws {
        let first = try LowLevelTexture(descriptor: .init(pixelFormat: .rgba8Unorm, width: 2, height: 2)), resource = try TextureResource(from: first)
        resource.replace(with: first)
        #expect(resource.isDecoded)
        resource.replace(with: try LowLevelTexture(descriptor: .init(pixelFormat: .r8Unorm, width: 4, height: 1)))
        #expect(!resource.isDecoded && resource.width == 4 && resource.pixelFormat == .r8Unorm)
    }
}
