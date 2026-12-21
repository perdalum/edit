import AppKit
import UniformTypeIdentifiers

final class DocumentController: NSDocumentController {
    override func typeForContents(of url: URL) throws -> String {
        // The document reader validates the contents, including extensionless text files.
        "public.plain-text"
    }

    override func beginOpenPanel(_ panel: NSOpenPanel, forTypes types: [String]?,
                                 completionHandler: @escaping (Int) -> Void) {
        super.beginOpenPanel(panel, forTypes: nil, completionHandler: completionHandler)
    }
}

@objc(PlainTextDocument)
final class PlainTextDocument: NSDocument {
    var file = PlainTextFile()
    override class var autosavesInPlace: Bool { true }
    override class var preservesVersions: Bool { true }

    override func makeWindowControllers() {
        let controller = EditorWindowController()
        addWindowController(controller)
        controller.loadDocument(self)
    }

    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { true }

    override func read(from data: Data, ofType typeName: String) throws {
        let preferred = onMain {
            self.file.text.isEmpty || self.file.encoding == .utf8 ? nil : self.file.encoding
        }
        let decode = {
            try PlainTextFile.decode(data, preferredEncoding: preferred) { previews in
                try onMain { Result { try chooseEncoding(previews) } }.get()
            }
        }
        let decoded: PlainTextFile
        if Thread.isMainThread && data.count > PlainTextFile.previewByteLimit {
            // AppKit can still call synchronous reads, for example when reverting a document.
            decoded = try MainActor.assumeIsolated { try readWithProgress(decode) }
        } else {
            decoded = try decode()
        }
        onMain {
            self.file = decoded
            for case let controller as EditorWindowController in self.windowControllers {
                controller.loadDocument(self, isReload: true)
            }
        }
    }

    override func data(ofType typeName: String) throws -> Data { try file.data() }

    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        // The user’s filename determines the extension for a plain-text document.
        nil
    }

    override func prepareSavePanel(_ panel: NSSavePanel) -> Bool {
        guard super.prepareSavePanel(panel) else { return false }
        panel.allowedContentTypes = []
        panel.allowsOtherFileTypes = true
        panel.isExtensionHidden = false
        if fileURL == nil, !panel.nameFieldStringValue.contains(".") {
            panel.nameFieldStringValue += ".txt"
        }
        return true
    }

    @objc func saveUTF8Copy(_ sender: Any?) {
        guard let window = windowForSheet else { return }
        let panel = NSSavePanel()
        panel.title = "Save a UTF-8 Copy"
        panel.nameFieldStringValue = suggestedCopyName
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do { try await self.writeUTF8Copy(to: url) }
                catch { self.presentError(error) }
            }
        }
    }

    var suggestedCopyName: String {
        guard let fileURL else { return "Untitled UTF-8.txt" }
        let stem = fileURL.deletingPathExtension().lastPathComponent
        let ext = fileURL.pathExtension
        return stem + " UTF-8" + (ext.isEmpty ? "" : "." + ext)
    }

    @MainActor
    func writeUTF8Copy(to destination: URL) async throws {
        let openFiles = ([fileURL] + NSDocumentController.shared.documents.map(\.fileURL)).compactMap { $0 }
        let snapshot = PlainTextFile(text: file.text)
        try await Task.detached {
            func checkDestination(_ url: URL) throws {
                let target = url.standardizedFileURL.resolvingSymlinksInPath()
                let targetID = try fileIdentity(target)
                for source in openFiles {
                    let path = source.standardizedFileURL.resolvingSymlinksInPath()
                    if path == target { throw PlainTextFile.FileProblem.openCopyDestination }
                    if let targetID, let sourceID = try fileIdentity(path), sourceID == targetID {
                        throw PlainTextFile.FileProblem.openCopyDestination
                    }
                }
            }
            try checkDestination(destination)
            let bytes = try snapshot.data()
            var coordinationError: NSError?
            var writeResult: Result<Void, Error>?
            NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing,
                                           error: &coordinationError) { url in
                writeResult = Result {
                    try checkDestination(url)
                    try bytes.write(to: url, options: .atomic)
                }
            }
            if let coordinationError { throw coordinationError }
            guard let writeResult else { throw CocoaError(.fileWriteUnknown) }
            try writeResult.get()
        }.value
    }

    override func printOperation(withSettings settings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: settings)
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        let width = max(100, info.paperSize.width - info.leftMargin - info.rightMargin)
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 1))
        let dark = Preferences.shared.theme.isDark(in: NSApp.effectiveAppearance)
        view.font = (windowControllers.first as? EditorWindowController)?.configuredFont
            ?? Preferences.shared.font(Preferences.shared.defaultMode(dark: dark), dark: dark)
        view.string = file.text
        view.textColor = .black
        view.drawsBackground = false
        view.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        if let manager = view.layoutManager, let container = view.textContainer {
            manager.ensureLayout(for: container)
            view.setFrameSize(NSSize(width: width, height: ceil(manager.usedRect(for: container).height) + 2))
        }
        return NSPrintOperation(view: view, printInfo: info)
    }
}

// stat follows symlinks and identifies hard links by device and inode.
private func fileIdentity(_ url: URL) throws -> (dev_t, ino_t)? {
    var info = stat()
    return try url.withUnsafeFileSystemRepresentation { path in
        guard let path else { throw CocoaError(.fileWriteInvalidFileName) }
        if stat(path, &info) == 0 { return (info.st_dev, info.st_ino) }
        if errno == ENOENT { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

// A synchronous AppKit read can be inside a nested modal loop on the main queue.
// Deliver UI work through that run loop, even when the main queue is already busy.
private func onMain<T>(_ work: @escaping @MainActor () -> T) -> T {
    if Thread.isMainThread { return MainActor.assumeIsolated { work() } }
    var result: T!
    let operation = BlockOperation { result = MainActor.assumeIsolated { work() } }
    operation.performSelector(onMainThread: #selector(Operation.start), with: nil, waitUntilDone: true,
                              modes: [RunLoop.Mode.common.rawValue, RunLoop.Mode.modalPanel.rawValue])
    return result
}

@MainActor
private func readWithProgress(_ decode: @escaping () throws -> PlainTextFile) throws -> PlainTextFile {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 56),
                        styleMask: [.titled], backing: .buffered, defer: false)
    panel.title = "Reading document…"
    let progress = NSProgressIndicator(frame: NSRect(x: 20, y: 20, width: 240, height: 16))
    panel.contentView?.addSubview(progress)
    progress.startAnimation(nil)
    panel.center()
    var result: Result<PlainTextFile, Error>?
    DispatchQueue.global(qos: .userInitiated).async {
        let decoded = Result { try decode() }
        RunLoop.main.perform(inModes: [.common, .modalPanel]) { result = decoded }
    }
    let session = NSApp.beginModalSession(for: panel)
    defer {
        NSApp.endModalSession(session)
        panel.orderOut(nil)
    }
    while result == nil {
        NSApp.runModalSession(session)
        RunLoop.main.run(mode: .modalPanel, before: Date(timeIntervalSinceNow: 0.05))
    }
    return try result!.get()
}

@MainActor
private func chooseEncoding(_ previews: [PlainTextFile.EncodingPreview]) throws -> String.Encoding {
    let alert = NSAlert()
    alert.messageText = "Choose the file’s text encoding"
    alert.informativeText = "Check the preview, especially accented characters. Edit will use this encoding when you save."
    alert.addButton(withTitle: "Open")
    alert.addButton(withTitle: "Cancel")
    let popup = NSPopUpButton()
    popup.addItems(withTitles: previews.map { String.localizedName(of: $0.encoding) })
    let preview = NSTextField(wrappingLabelWithString: "")
    preview.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
    preview.maximumNumberOfLines = 4
    let stack = NSStackView(views: [popup, preview])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.frame = NSRect(x: 0, y: 0, width: 360, height: 100)
    preview.preferredMaxLayoutWidth = 350
    let refresh = {
        preview.stringValue = previews[popup.indexOfSelectedItem].text
    }
    let action = ClosureTarget(refresh)
    popup.target = action
    popup.action = #selector(ClosureTarget.performAction)
    refresh()
    alert.accessoryView = stack
    guard withExtendedLifetime(action, { alert.runModal() }) == .alertFirstButtonReturn else { throw CocoaError(.userCancelled) }
    return previews[popup.indexOfSelectedItem].encoding
}

final class ClosureTarget: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func performAction() { action() }
}
