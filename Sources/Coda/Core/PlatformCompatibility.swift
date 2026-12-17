#if os(macOS)
import AppKit
import SwiftUI

public typealias PlatformImage = NSImage
public typealias PlatformColor = NSColor
public typealias PlatformView = NSView
public typealias PlatformFont = NSFont
public typealias PlatformViewRepresentable = NSViewRepresentable

public extension Image {
    init(platformImage: PlatformImage) {
        self.init(nsImage: platformImage)
    }
}

public extension PlatformImage {
    /// Renders the image into a circle of the given point diameter.
    func circularCropped(diameter: CGFloat) -> PlatformImage {
        let target = NSImage(size: NSSize(width: diameter, height: diameter))
        target.lockFocus()
        let rect = NSRect(x: 0, y: 0, width: diameter, height: diameter)
        NSBezierPath(ovalIn: rect).addClip()
        let sourceAspect = size.width / max(size.height, 1)
        var drawRect = rect
        if sourceAspect > 1 {
            drawRect.size.width = diameter * sourceAspect
            drawRect.origin.x = -(drawRect.width - diameter) / 2
        } else if sourceAspect < 1 {
            drawRect.size.height = diameter / sourceAspect
            drawRect.origin.y = -(drawRect.height - diameter) / 2
        }
        draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
        target.unlockFocus()
        return target
    }

    var cgImageRef: CGImage? {
        var rect = NSRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}

public enum Platform {
    public static var isReduceMotionEnabled: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    public static var pasteboardString: String? { NSPasteboard.general.string(forType: .string) }

    public static func copyToPasteboard(string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    public static var windowBackgroundColor: Color {
        Color(nsColor: .windowBackgroundColor)
    }
}

#elseif os(iOS)
import UIKit
import SwiftUI

public typealias PlatformImage = UIImage
public typealias PlatformColor = UIColor
public typealias PlatformView = UIView
public typealias PlatformFont = UIFont
public typealias PlatformViewRepresentable = UIViewRepresentable

public extension Image {
    init(platformImage: PlatformImage) {
        self.init(uiImage: platformImage)
    }
}

public extension PlatformImage {
    /// Renders the image into a circle of the given point diameter.
    func circularCropped(diameter: CGFloat) -> PlatformImage {
        let size = CGSize(width: diameter, height: diameter)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(ovalIn: rect).addClip()
            let sourceAspect = self.size.width / max(self.size.height, 1)
            var drawRect = rect
            if sourceAspect > 1 {
                drawRect.size.width = diameter * sourceAspect
                drawRect.origin.x = -(drawRect.width - diameter) / 2
            } else if sourceAspect < 1 {
                drawRect.size.height = diameter / sourceAspect
                drawRect.origin.y = -(drawRect.height - diameter) / 2
            }
            self.draw(in: drawRect)
        }
    }

    var cgImageRef: CGImage? {
        cgImage
    }
}

public enum Platform {
    public static var isReduceMotionEnabled: Bool {
        UIAccessibility.isReduceMotionEnabled
    }

    public static var pasteboardString: String? { UIPasteboard.general.string }

    public static func copyToPasteboard(string: String) {
        UIPasteboard.general.string = string
    }

    public static var windowBackgroundColor: Color {
        Color(uiColor: .systemBackground)
    }
}
#endif

extension View {
    /// Suppress the system focus ring on a decorative button (e.g. the album
    /// artwork that opens the now-playing page / album). macOS 27 draws the
    /// blue focus ring on these far more eagerly, which read as a stray border
    /// on the artwork (#97). No-op on OS versions without the modifier.
    @ViewBuilder
    func noFocusRing() -> some View {
        if #available(macOS 14.0, iOS 17.0, *) {
            focusEffectDisabled()
        } else {
            self
        }
    }

    // MARK: - iOS 15 compatibility view modifiers

    /// `contentTransition(.opacity)` is iOS 17.0+, no-op on earlier systems.
    @ViewBuilder
    func compatOpacityTransition() -> some View {
        if #available(iOS 17.0, *) { contentTransition(.opacity) } else { self }
    }

    /// `scrollContentBackground(.hidden)` is iOS 16.0+, no-op on iOS 15.
    @ViewBuilder
    func compatHiddenScrollBackground() -> some View {
        if #available(iOS 16.0, *) { scrollContentBackground(.hidden) } else { self }
    }

    /// `presentationDetents([.height(height)])` is iOS 16.0+, no-op on iOS 15.
    @ViewBuilder
    func compatSheetHeight(_ height: CGFloat) -> some View {
        #if os(iOS)
        if #available(iOS 16.0, *) { presentationDetents([.height(height)]) } else { self }
        #else
        self
        #endif
    }

    /// `formStyle(.grouped)` is iOS 16.0+, no-op on iOS 15.
    @ViewBuilder
    func compatGroupedForm() -> some View {
        if #available(iOS 16.0, *) { formStyle(.grouped) } else { self }
    }
}

/// `LabeledContent` is iOS 16.0+. On iOS 15, fall back to an HStack layout.
struct AppLabeledContent: View {
    let title: LocalizedStringKey
    let value: String

    init(_ title: LocalizedStringKey, value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            LabeledContent(title, value: value)
        } else {
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - iOS 15 compatible text prompt

/// The keyboard styles a `compatTextPrompt` understands.
enum CompatKeyboardKind {
    case `default`
    case url
}

#if os(iOS)
/// Presents a native `UIAlertController` with a text field. SwiftUI's
/// `.alert` with a `TextField` inside only shows the field on iOS 16+;
/// on iOS 15 the field is silently dropped, leaving an input-less alert.
private struct CompatTextPromptPresenter: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let title: String
    let message: String?
    let placeholder: String
    @Binding var text: String
    let confirmTitle: String
    let keyboardType: UIKeyboardType
    let onConfirm: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.parent = self
        if isPresented {
            guard !context.coordinator.isPresenting else { return }
            context.coordinator.isPresenting = true
            DispatchQueue.main.async {
                context.coordinator.present(from: controller)
            }
        } else if context.coordinator.isPresenting {
            context.coordinator.dismissAlert()
        }
    }

    final class Coordinator: NSObject {
        var parent: CompatTextPromptPresenter
        var isPresenting = false
        private weak var alert: UIAlertController?

        init(_ parent: CompatTextPromptPresenter) {
            self.parent = parent
        }

        func present(from controller: UIViewController) {
            // If the presenting controller went away while the async block was
            // queued, let the next update retry instead of sticking "presenting".
            guard parent.isPresented, alert == nil else {
                isPresenting = false
                return
            }
            guard controller.view.window != nil else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak controller] in
                    guard let self, let controller else { return }
                    self.present(from: controller)
                }
                return
            }
            var presenter: UIViewController = controller
            while let next = presenter.presentedViewController { presenter = next }
            let alert = UIAlertController(title: parent.title, message: parent.message, preferredStyle: .alert)
            alert.addTextField { [weak self] field in
                guard let self else { return }
                field.placeholder = self.parent.placeholder
                field.text = self.parent.text
                field.keyboardType = self.parent.keyboardType
                field.autocapitalizationType = .none
                field.autocorrectionType = .no
                field.clearButtonMode = .whileEditing
                field.addTarget(self, action: #selector(Self.textDidChange(_:)), for: .editingChanged)
            }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
                self?.finish()
            })
            alert.addAction(UIAlertAction(title: self.parent.confirmTitle, style: .default) { [weak self] _ in
                guard let self else { return }
                if let field = alert.textFields?.first { self.parent.text = field.text ?? "" }
                let action = self.parent.onConfirm
                // Run the action before clearing isPresented: callers bind the
                // dismissal to their editor state (e.g. a playlist name), which
                // the action still needs.
                self.alert = nil
                self.isPresenting = false
                action()
                if self.parent.isPresented { self.parent.isPresented = false }
            })
            self.alert = alert
            presenter.present(alert, animated: true)
        }

        @objc private func textDidChange(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func dismissAlert() {
            guard let alert else {
                isPresenting = false
                return
            }
            alert.dismiss(animated: true) { [weak self] in
                self?.finish(alreadyDismissed: true)
            }
        }

        private func finish(alreadyDismissed: Bool = false) {
            alert = nil
            isPresenting = false
            if parent.isPresented { parent.isPresented = false }
            _ = alreadyDismissed
        }
    }
}
#endif

extension View {
    /// An alert that asks for a line of text. On iOS 15 the SwiftUI `.alert`
    /// action builder ignores `TextField`, so this presents a UIKit alert
    /// instead; on macOS it keeps the native SwiftUI alert.
    @ViewBuilder
    func compatTextPrompt(
        isPresented: Binding<Bool>,
        title: String,
        message: String? = nil,
        placeholder: String,
        text: Binding<String>,
        confirmTitle: String,
        keyboard: CompatKeyboardKind = .default,
        onConfirm: @escaping () -> Void
    ) -> some View {
        #if os(iOS)
        let keyboardType: UIKeyboardType = keyboard == .url ? .URL : .default
        background(
            CompatTextPromptPresenter(
                isPresented: isPresented,
                title: title,
                message: message,
                placeholder: placeholder,
                text: text,
                confirmTitle: confirmTitle,
                keyboardType: keyboardType,
                onConfirm: onConfirm
            )
            .frame(width: 0, height: 0)
        )
        #else
        alert(title, isPresented: isPresented) {
            TextField(placeholder, text: text)
            Button(confirmTitle) { onConfirm() }
            Button("取消", role: .cancel) {}
        } message: {
            if let message { Text(message) }
        }
        #endif
    }
}
