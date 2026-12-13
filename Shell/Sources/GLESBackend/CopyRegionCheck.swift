import CAndroidShell
import Foundation
import ShellCore

/// `-CopyRegionCheck`: copies a region out of a texture through
/// `GLDevice.copyRegion` with GL's scissor test on and a scissor that holds
/// one pixel of the copy, as a cut-out made in the middle of a scissored draw
/// is (the band of an effect's blur), reads the copy back and says in the
/// log whether every pixel of it arrived and the scissor test is still on.
/// The demos' CI runs it on each platform's GL.
enum CopyRegionCheck {
    static let argument = "-CopyRegionCheck"

    /// Runs with the context current, before the renderer's first frame;
    /// GL's scissor and framebuffer are as they were afterwards.
    static func run() {
        let device = GLDevice()
        let side = 8, cut = 4
        let source = device.createTexture(width: side, height: side, pixels: Data(repeating: 255, count: side * side * 4))
        guard source != 0 else {
            Log.error("copy region check: no texture to copy from")
            return
        }
        defer { device.deleteTexture(source) }

        glEnable(GLenum(GL_SCISSOR_TEST))
        glScissor(0, 0, 1, 1)
        let copy = device.copyRegion(of: source, x: 2, y: 2, width: cut, height: cut)
        var scissorKept: GLint = 0
        glGetIntegerv(GLenum(GL_SCISSOR_TEST), &scissorKept)
        glDisable(GLenum(GL_SCISSOR_TEST))
        guard copy != 0 else {
            Log.error("copy region check: the copy failed")
            return
        }
        defer { device.deleteTexture(copy) }

        var bound: GLint = 0
        glGetIntegerv(GLenum(GL_FRAMEBUFFER_BINDING), &bound)
        var framebuffer: GLuint = 0
        glGenFramebuffers(1, &framebuffer)
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), framebuffer)
        glFramebufferTexture2D(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_TEXTURE_2D), copy, 0)
        var pixels = [UInt8](repeating: 0, count: cut * cut * 4)
        glPixelStorei(GLenum(GL_PACK_ALIGNMENT), 1)
        glReadPixels(0, 0, GLsizei(cut), GLsizei(cut), GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), &pixels)
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), GLuint(bound))
        glDeleteFramebuffers(1, &framebuffer)

        let copied = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] == 255 }.count
        if copied == cut * cut, scissorKept != 0 {
            Log.info("copy region check: all \(copied) pixels copied under a scissor, which stays on")
        } else {
            Log.error("copy region check: \(copied) of \(cut * cut) pixels copied under a scissor, which is \(scissorKept != 0 ? "still on" : "now off")")
        }
    }
}
