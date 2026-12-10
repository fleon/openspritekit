// The page's input as the game takes it: pointers as touches, keys by their
// USB HID usage (UIKit's, and SDL's scancodes), typing for a text field,
// gamepads in GameController's terms, and Escape as Back.

export interface InputExports {
    ska_web_pointer(phase: number, id: number, x: number, y: number): void;
    ska_web_key(usage: number, modifiers: number): void;
    ska_web_back(): number;
    ska_web_text(bytes: number, length: number): void;
    ska_web_gamepad(kind: number, pad: number, button: number, x: number, y: number): void;
}

// KeyboardEvent.code to the key's HID usage (page 7).
const usages: Record<string, number> = {
    Enter: 40, Escape: 41, Backspace: 42, Tab: 43, Space: 44, Minus: 45, Equal: 46,
    BracketLeft: 47, BracketRight: 48, Backslash: 49, Semicolon: 51, Quote: 52, Backquote: 53,
    Comma: 54, Period: 55, Slash: 56, CapsLock: 57,
    PrintScreen: 70, ScrollLock: 71, Pause: 72, Insert: 73, Home: 74, PageUp: 75, Delete: 76,
    End: 77, PageDown: 78, ArrowRight: 79, ArrowLeft: 80, ArrowDown: 81, ArrowUp: 82,
    NumLock: 83, NumpadDivide: 84, NumpadMultiply: 85, NumpadSubtract: 86, NumpadAdd: 87,
    NumpadEnter: 88, Numpad0: 98, NumpadDecimal: 99, IntlBackslash: 100, ContextMenu: 101,
    ControlLeft: 224, ShiftLeft: 225, AltLeft: 226, MetaLeft: 227,
    ControlRight: 228, ShiftRight: 229, AltRight: 230, MetaRight: 231,
};
for (let index = 0; index < 26; index++) usages[`Key${String.fromCharCode(65 + index)}`] = 4 + index;
for (let digit = 1; digit <= 9; digit++) {
    usages[`Digit${digit}`] = 29 + digit;
    usages[`Numpad${digit}`] = 88 + digit;
}
usages.Digit0 = 39;
for (let key = 1; key <= 12; key++) usages[`F${key}`] = 57 + key;

// UIKit's modifier bits (UIKeyModifierFlags).
function modifiers(event: KeyboardEvent): number {
    let flags = 0;
    if (event.getModifierState("CapsLock")) flags |= 1 << 16;
    if (event.shiftKey) flags |= 1 << 17;
    if (event.ctrlKey) flags |= 1 << 18;
    if (event.altKey) flags |= 1 << 19;
    if (event.metaKey) flags |= 1 << 20;
    return flags;
}

// The standard gamepad layout's buttons, as the shell numbers them: a, b, x,
// y, left shoulder, right shoulder, menu.
const padButtons: [number, number][] = [[0, 0], [1, 1], [2, 2], [3, 3], [4, 4], [5, 5], [9, 6]];
const dpadUp = 12, dpadDown = 13, dpadLeft = 14, dpadRight = 15;

interface PadState {
    buttons: boolean[];
    dpad: [number, number];
    stick: [number, number];
}

export class Input {
    private readonly textField: HTMLInputElement;
    private readonly pads = new Map<number, PadState>();
    private readonly encoder = new TextEncoder();
    private takingText = false;

    constructor(
        private readonly canvas: HTMLCanvasElement,
        private readonly module: () => InputExports | null,
        private readonly allocBytes: (data: Uint8Array) => number,
        private readonly free: (pointer: number) => void,
    ) {
        canvas.style.touchAction = "none";
        canvas.tabIndex = 0;
        canvas.style.outline = "none";

        const pointers = new Set<number>();
        const send = (phase: number, event: PointerEvent) => {
            const rect = canvas.getBoundingClientRect();
            const x = (event.clientX - rect.left) / Math.max(rect.width, 1);
            const y = (event.clientY - rect.top) / Math.max(rect.height, 1);
            this.module()?.ska_web_pointer(phase, event.pointerId, x, y);
        };
        canvas.addEventListener("pointerdown", (event) => {
            if (event.pointerType === "mouse" && event.button !== 0) return;
            event.preventDefault();
            canvas.focus({ preventScroll: true });
            canvas.setPointerCapture(event.pointerId);
            pointers.add(event.pointerId);
            send(0, event);
        });
        canvas.addEventListener("pointermove", (event) => {
            if (!pointers.has(event.pointerId)) return;
            for (const coalesced of event.getCoalescedEvents?.() ?? [event]) send(1, coalesced);
        });
        const end = (phase: number) => (event: PointerEvent) => {
            if (!pointers.delete(event.pointerId)) return;
            send(phase, event);
        };
        canvas.addEventListener("pointerup", end(2));
        canvas.addEventListener("pointercancel", end(3));
        canvas.addEventListener("lostpointercapture", end(3));
        canvas.addEventListener("contextmenu", (event) => event.preventDefault());

        // Keys while the game has the focus: the canvas, or the field that
        // takes its typing.
        const keydown = (event: KeyboardEvent) => {
            const module = this.module();
            if (!module) return;
            if (event.code === "Escape") {
                if (!event.repeat) module.ska_web_back();
                event.preventDefault();
                return;
            }
            const usage = usages[event.code];
            if (usage === undefined) return;
            if (!event.repeat) module.ska_web_key(usage, modifiers(event));
            // Keep the page from scrolling or tabbing away; typing still
            // reaches the field, as its input events.
            if (!this.takingText && !event.metaKey && !event.ctrlKey) event.preventDefault();
        };
        canvas.addEventListener("keydown", keydown);

        // The field a text field's typing goes through: it raises a phone's
        // keyboard, and takes input methods and pastes.
        this.textField = document.createElement("input");
        this.textField.type = "text";
        this.textField.autocomplete = "off";
        this.textField.setAttribute("autocapitalize", "off");
        this.textField.spellcheck = false;
        this.textField.setAttribute("aria-hidden", "true");
        Object.assign(this.textField.style, {
            position: "absolute", opacity: "0", pointerEvents: "none", border: "0", padding: "0",
            margin: "0", background: "transparent", color: "transparent", caretColor: "transparent",
            fontSize: "16px", left: "0", top: "0", width: "1px", height: "1px",
        });
        this.textField.addEventListener("keydown", keydown);
        this.textField.addEventListener("input", (event) => {
            const data = (event as InputEvent).data;
            if (data) this.sendText(data);
            this.textField.value = "";
        });
        this.textField.addEventListener("blur", () => {
            if (this.takingText) this.textField.focus({ preventScroll: true });
        });
        canvas.parentElement?.appendChild(this.textField);
    }

    /** Takes typing for a field at a rect in points (CSS pixels on the canvas), or stops. */
    textInput(show: boolean, x: number, y: number, width: number, height: number): void {
        this.takingText = show;
        if (show) {
            Object.assign(this.textField.style, {
                left: `${this.canvas.offsetLeft + x}px`, top: `${this.canvas.offsetTop + y}px`,
                width: `${Math.max(width, 1)}px`, height: `${Math.max(height, 1)}px`,
            });
            this.textField.focus({ preventScroll: true });
        } else {
            this.textField.blur();
            this.canvas.focus({ preventScroll: true });
        }
    }

    private sendText(text: string): void {
        const module = this.module();
        if (!module) return;
        const bytes = this.encoder.encode(text);
        const pointer = this.allocBytes(bytes);
        module.ska_web_text(pointer, bytes.length);
        this.free(pointer);
    }

    /** Reads the gamepads, once a frame, and sends what changed. */
    pollGamepads(): void {
        const module = this.module();
        if (!module || !navigator.getGamepads) return;
        const seen = new Set<number>();
        for (const pad of navigator.getGamepads()) {
            if (!pad || !pad.connected) continue;
            seen.add(pad.index);
            let state = this.pads.get(pad.index);
            if (!state) {
                state = { buttons: [], dpad: [0, 0], stick: [0, 0] };
                this.pads.set(pad.index, state);
                module.ska_web_gamepad(0, pad.index, 0, 0, 0);
            }
            const pressed = (index: number) => pad.buttons[index]?.pressed ?? false;
            for (const [index, button] of padButtons) {
                const down = pressed(index);
                if (down !== (state.buttons[index] ?? false)) {
                    state.buttons[index] = down;
                    module.ska_web_gamepad(4, pad.index, button, down ? 1 : 0, 0);
                }
            }
            const dpad: [number, number] = [
                (pressed(dpadRight) ? 1 : 0) - (pressed(dpadLeft) ? 1 : 0),
                (pressed(dpadUp) ? 1 : 0) - (pressed(dpadDown) ? 1 : 0),
            ];
            if (dpad[0] !== state.dpad[0] || dpad[1] !== state.dpad[1]) {
                state.dpad = dpad;
                module.ska_web_gamepad(2, pad.index, 0, dpad[0], dpad[1]);
            }
            // The left stick, y up as GameController has it.
            const stick: [number, number] = [pad.axes[0] ?? 0, -(pad.axes[1] ?? 0)];
            if (Math.abs(stick[0] - state.stick[0]) > 0.01 || Math.abs(stick[1] - state.stick[1]) > 0.01) {
                state.stick = stick;
                module.ska_web_gamepad(3, pad.index, 0, stick[0], stick[1]);
            }
        }
        for (const index of [...this.pads.keys()]) {
            if (seen.has(index)) continue;
            this.pads.delete(index);
            module.ska_web_gamepad(1, index, 0, 0, 0);
        }
    }
}
