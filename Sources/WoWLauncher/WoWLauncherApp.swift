import SwiftUI
import AppKit

// WoW Launcher v0.2 — WoW 3.3.5a (32-bit, DirectX 9) en Apple Silicon.
// Motor integrado: MoBetta (Wine parcheado + x87sidecar + mtld3d) en
// Contents/SharedSupport/wine. El usuario elige la CARPETA del juego; el
// launcher detecta Wow.exe y los realmlist.wtf, y permite cambiar el realm
// sin tocar ningún otro archivo del cliente.

final class LauncherModel: ObservableObject {
    @Published var gameFolderPath: String = ""
    @Published var status: String = "Listo"
    @Published var isRunning: Bool = false
    @Published var realmAddress: String = ""
    @Published var realmListPaths: [String] = []
    @Published var realmListRawText: String = ""
    @Published var showRawRealmList: Bool = false

    private var gameProcess: Process?

    var appSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("WoWLauncher", isDirectory: true)
    }
    var prefixURL: URL { appSupport.appendingPathComponent("prefix", isDirectory: true) }
    var logURL: URL { appSupport.appendingPathComponent("wine.log") }

    var engineURL: URL? {
        let engine = Bundle.main.bundleURL
            .appendingPathComponent("Contents/SharedSupport/wine", isDirectory: true)
        return FileManager.default.fileExists(atPath: engine.path) ? engine : nil
    }
    var wineURL: URL? { engineURL?.appendingPathComponent("bin/wine") }
    var wineserverURL: URL? { engineURL?.appendingPathComponent("bin/wineserver") }

    var rosettaInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
    }

    var gameFolderURL: URL? {
        gameFolderPath.isEmpty ? nil : URL(fileURLWithPath: gameFolderPath, isDirectory: true)
    }

    /// Wow.exe dentro de la carpeta elegida, sin importar mayúsculas.
    var wowExeURL: URL? {
        guard let folder = gameFolderURL,
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return nil }
        return items.first { $0.lastPathComponent.lowercased() == "wow.exe" }
    }

    init() {
        if let saved = UserDefaults.standard.string(forKey: "gameFolderPath"), !saved.isEmpty {
            gameFolderPath = saved
        } else if let oldExe = UserDefaults.standard.string(forKey: "wowPath"), !oldExe.isEmpty {
            // Migración desde la v0.1, que guardaba la ruta al ejecutable.
            gameFolderPath = URL(fileURLWithPath: oldExe).deletingLastPathComponent().path
        }
        refreshGameFolder()
    }

    // MARK: - Carpeta del juego

    func chooseGameFolder() {
        let panel = NSOpenPanel()
        panel.title = "Elige la carpeta del juego (donde está Wow.exe)"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            // Si elige una subcarpeta típica, subimos a la raíz del cliente.
            var folder = url
            if ["data", "interface", "wtf"].contains(folder.lastPathComponent.lowercased()) {
                folder = folder.deletingLastPathComponent()
            }
            gameFolderPath = folder.path
            UserDefaults.standard.set(gameFolderPath, forKey: "gameFolderPath")
            refreshGameFolder()
        }
    }

    func refreshGameFolder() {
        refreshRealmList()
        guard let folder = gameFolderURL else { return }
        if let exe = wowExeURL {
            status = "Cliente detectado: \(exe.lastPathComponent) en \(folder.lastPathComponent)"
        } else if FileManager.default.fileExists(atPath: folder.path) {
            status = "En esa carpeta no veo Wow.exe. Elige la raíz del cliente 3.3.5a."
        }
    }

    // MARK: - Realm (realmlist.wtf)

    /// Todos los realmlist.wtf del cliente: raíz y Data/<locale>/.
    private func findRealmListFiles() -> [URL] {
        guard let folder = gameFolderURL else { return [] }
        var found: [URL] = []
        let rootFile = folder.appendingPathComponent("realmlist.wtf")
        if FileManager.default.fileExists(atPath: rootFile.path) { found.append(rootFile) }
        let dataDir = folder.appendingPathComponent("Data", isDirectory: true)
        if let locales = try? FileManager.default.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: nil) {
            for locale in locales.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let file = locale.appendingPathComponent("realmlist.wtf")
                if FileManager.default.fileExists(atPath: file.path) { found.append(file) }
            }
        }
        return found
    }

    private func parseRealmAddress(from text: String) -> String {
        for line in text.components(separatedBy: .newlines) {
            let parts = line.trimmingCharacters(in: .whitespaces)
                .split(separator: " ", omittingEmptySubsequences: true)
            if parts.count >= 3, parts[0].lowercased() == "set", parts[1].lowercased() == "realmlist" {
                return String(parts[2])
            }
        }
        return ""
    }

    func refreshRealmList() {
        let files = findRealmListFiles()
        realmListPaths = files.map { $0.path }
        if let first = files.first,
           let text = try? String(contentsOf: first, encoding: .utf8) {
            realmListRawText = text
            let current = parseRealmAddress(from: text)
            if !current.isEmpty { realmAddress = current }
        } else {
            realmListRawText = ""
        }
    }

    /// Acepta "logon.servidor.com", "1.2.3.4" o la línea completa pegada.
    private func normalizedRealmAddress() -> String? {
        var value = realmAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = value.lowercased()
        if lower.hasPrefix("set realmlist") {
            value = String(value.dropFirst("set realmlist".count))
                .trimmingCharacters(in: .whitespaces)
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_:"))
        guard !value.isEmpty, value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return value
    }

    private func backupOnce(_ url: URL) {
        let backup = url.appendingPathExtension("bak")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try? FileManager.default.copyItem(at: url, to: backup)
        }
    }

    func saveRealm() {
        guard let folder = gameFolderURL else {
            status = "Elige primero la carpeta del juego"
            return
        }
        guard let realm = normalizedRealmAddress() else {
            status = "Realm no válido: escribe solo el host o IP, sin espacios. Ej: logon.miservidor.com"
            return
        }
        var files = findRealmListFiles()
        if files.isEmpty {
            // Sin realmlist: lo creamos donde 3.3.5a lo busca, Data/<locale>/.
            let dataDir = folder.appendingPathComponent("Data", isDirectory: true)
            let locales = (try? FileManager.default.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: nil)) ?? []
            let targetDir = locales.first ?? folder
            let newFile = targetDir.appendingPathComponent("realmlist.wtf")
            do {
                try "set realmlist \(realm)\n".write(to: newFile, atomically: true, encoding: .utf8)
                files = [newFile]
            } catch {
                status = "No pude crear realmlist.wtf: \(error.localizedDescription)"
                return
            }
        }
        do {
            for file in files {
                backupOnce(file)
                var text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                if let regex = try? NSRegularExpression(
                    pattern: "(?im)^[ \\t]*set[ \\t]+realmlist[ \\t]+.*$") {
                    let range = NSRange(text.startIndex..., in: text)
                    if regex.firstMatch(in: text, range: range) != nil {
                        text = regex.stringByReplacingMatches(
                            in: text, range: range,
                            withTemplate: "set realmlist \(realm)")
                    } else {
                        if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
                        text += "set realmlist \(realm)\n"
                    }
                }
                try text.write(to: file, atomically: true, encoding: .utf8)
            }
            realmAddress = realm
            refreshRealmList()
            status = "Realm guardado: \(realm) (\(files.count) realmlist.wtf actualizado\(files.count == 1 ? "" : "s"), respaldo .bak si no existía)"
        } catch {
            status = "No pude guardar el realm: \(error.localizedDescription)"
        }
    }

    func saveRealmListRaw() {
        guard let firstPath = realmListPaths.first else { return }
        let url = URL(fileURLWithPath: firstPath)
        backupOnce(url)
        do {
            try realmListRawText.write(to: url, atomically: true, encoding: .utf8)
            refreshRealmList()
            status = "realmlist.wtf guardado tal cual (respaldo .bak si no existía)"
        } catch {
            status = "No pude guardar realmlist.wtf: \(error.localizedDescription)"
        }
    }

    // MARK: - Lanzar / matar

    private func wineEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["WINEPREFIX"] = prefixURL.path
        env["WINEDEBUG"] = "fixme-all"
        env["WINEDLLOVERRIDES"] = "mscoree,mshtml="
        // OJO: no poner ROSETTA_X87_PATH vacío; eso apaga x87sidecar.
        // Sin la variable, el motor usa bin/x87sidecar automáticamente.
        env.removeValue(forKey: "ROSETTA_X87_PATH")
        if let engine = engineURL {
            env["DYLD_FALLBACK_LIBRARY_PATH"] = engine.appendingPathComponent("lib").path
        }
        return env
    }

    func play() {
        guard let wine = wineURL, FileManager.default.isExecutableFile(atPath: wine.path) else {
            status = "No encuentro el motor integrado (Contents/SharedSupport/wine/bin/wine). Reconstruye la app con build.sh."
            return
        }
        guard let exe = wowExeURL, let folder = gameFolderURL else {
            status = "Elige la carpeta del juego y comprueba que dentro está Wow.exe"
            return
        }
        guard rosettaInstalled else {
            status = "Falta Rosetta 2. Instálalo en Terminal: softwareupdate --install-rosetta --agree-to-license"
            return
        }
        do {
            try FileManager.default.createDirectory(at: prefixURL, withIntermediateDirectories: true)
        } catch {
            status = "No pude crear el prefix: \(error.localizedDescription)"
            return
        }

        let firstRun = !FileManager.default.fileExists(
            atPath: prefixURL.appendingPathComponent("system.reg").path)
        status = firstRun ? "Creando el prefix (solo la primera vez)…" : "Lanzando WoW…"
        isRunning = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            if firstRun {
                self.runAndWait(executable: wine, arguments: ["wineboot", "--init"])
            }
            self.runGame(wine: wine, exe: exe, folder: folder)
        }
    }

    private func appendLog(_ text: String) {
        let line = text.hasSuffix("\n") ? text : text + "\n"
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    private func runAndWait(executable: URL, arguments: [String]) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = wineEnvironment()
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                appendLog(text)
            }
        } catch {
            appendLog("Error ejecutando \(executable.lastPathComponent): \(error)")
        }
    }

    private func runGame(wine: URL, exe: URL, folder: URL) {
        let process = Process()
        process.executableURL = wine
        process.arguments = [exe.path]
        process.currentDirectoryURL = folder
        process.environment = wineEnvironment()
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            process.standardOutput = handle
            process.standardError = handle
        }
        gameProcess = process
        do {
            try process.run()
            DispatchQueue.main.async { self.status = "WoW en marcha" }
            process.waitUntilExit()
            DispatchQueue.main.async {
                self.isRunning = false
                self.status = "WoW cerrado (código \(process.terminationStatus)). Log en \(self.logURL.path)"
            }
        } catch {
            DispatchQueue.main.async {
                self.isRunning = false
                self.status = "No pude lanzar Wine: \(error.localizedDescription)"
            }
        }
    }

    func killWine() {
        guard let server = wineserverURL else { return }
        let process = Process()
        process.executableURL = server
        process.arguments = ["-k"]
        process.environment = wineEnvironment()
        try? process.run()
        process.waitUntilExit()
        isRunning = false
        status = "Procesos Wine del prefix detenidos"
    }

    func openLog() { NSWorkspace.shared.open(logURL) }
    func openGameFolder() {
        if let folder = gameFolderURL { NSWorkspace.shared.open(folder) }
    }
}

struct ContentView: View {
    @StateObject private var model = LauncherModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("WoW 3.3.5a").font(.title2).bold()
            Text("Motor Wine integrado (MoBetta) · Apple Silicon · servidor privado")
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Carpeta del juego").font(.headline)
                HStack {
                    TextField("Carpeta donde está Wow.exe", text: $model.gameFolderPath)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.refreshGameFolder() }
                    Button("Elegir carpeta…") { model.chooseGameFolder() }
                }
                if let exe = model.wowExeURL {
                    Text("Detectado: \(exe.path)")
                        .font(.caption).foregroundColor(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Realm").font(.headline)
                HStack {
                    TextField("logon.miservidor.com", text: $model.realmAddress)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { model.saveRealm() }
                    Button("Guardar realm") { model.saveRealm() }
                }
                if model.realmListPaths.isEmpty {
                    Text("No detecto realmlist.wtf; al guardar lo creo en Data/<locale>/.")
                        .font(.caption).foregroundColor(.secondary)
                } else {
                    ForEach(model.realmListPaths, id: \.self) { path in
                        Text(path).font(.caption).foregroundColor(.secondary)
                    }
                }
                Toggle("Editar realmlist.wtf completo", isOn: $model.showRawRealmList)
                    .font(.callout)
                if model.showRawRealmList {
                    TextEditor(text: $model.realmListRawText)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 64)
                        .border(Color.secondary.opacity(0.4))
                    Button("Guardar archivo completo") { model.saveRealmListRaw() }
                        .disabled(model.realmListPaths.isEmpty)
                }
            }

            HStack(spacing: 10) {
                Button(model.isRunning ? "En marcha…" : "▶ Jugar") { model.play() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isRunning)
                Button("Matar Wine") { model.killWine() }
                Button("Ver log") { model.openLog() }
                Button("Abrir carpeta") { model.openGameFolder() }
            }

            Text(model.status)
                .font(.callout)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 580)
    }
}

@main
struct WoWLauncherApp: App {
    var body: some Scene {
        WindowGroup("WoW Launcher") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}
