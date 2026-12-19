import SwiftUI
import AppKit
import CryptoKit

// WoW Launcher v0.5 — WoW 3.3.5a (32-bit, DirectX 9) en Apple Silicon.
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
    @Published var selectedResolution: String = ""
    @Published var displayMode: String = "maximized"
    @Published var currentResolutionText: String = ""
    @Published var reshadeEnabled: Bool = UserDefaults.standard.bool(forKey: "reshadeEnabled") {
        didSet { UserDefaults.standard.set(reshadeEnabled, forKey: "reshadeEnabled") }
    }
    @Published var reshadeInstalled: Bool = false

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
        refreshDisplayInfo()
        refreshReShade()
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


    // MARK: - Pantalla y gráficos (WTF/Config.wtf)

    var configURL: URL? {
        gameFolderURL?.appendingPathComponent("WTF/Config.wtf")
    }

    /// Resolución nativa en píxeles de la pantalla principal.
    var nativeResolution: (Int, Int) {
        guard let screen = NSScreen.main else { return (1920, 1080) }
        let scale = screen.backingScaleFactor
        return (Int(screen.frame.width * scale), Int(screen.frame.height * scale))
    }

    private func aspectLabel(_ w: Int, _ h: Int) -> String {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let d = gcd(w, h)
        let (aw, ah) = (w / d, h / d)
        if aw <= 32 && ah <= 32 { return "\(aw):\(ah)" }
        return String(format: "%.2f:1", Double(w) / Double(h))
    }

    /// Muchas dimensiones: escalas del aspecto nativo + formatos comunes.
    /// Elegir una con el aspecto de tu pantalla evita que se vea achatado;
    /// una más ancha muestra más mundo a los lados, no estira.
    var resolutionOptions: [(value: String, label: String)] {
        let (nw, nh) = nativeResolution
        var seen = Set<String>()
        var options: [(String, String)] = []
        func add(_ w: Int, _ h: Int, _ note: String) {
            let value = "\(w)x\(h)"
            guard w >= 800, h >= 500, !seen.contains(value) else { return }
            seen.insert(value)
            options.append((value, "\(value) · \(aspectLabel(w, h))\(note)"))
        }
        add(nw, nh, " · nativa de tu pantalla")
        for factor in [1.25, 1.5, 2.0] {
            let w = Int((Double(nw) * factor / 2).rounded()) * 2
            let h = Int((Double(nh) * factor / 2).rounded()) * 2
            add(w, h, " · supersampling \(Int(factor * 100))%")
        }
        for factor in [0.85, 0.75, 0.66, 0.5] {
            let w = Int((Double(nw) * factor / 2).rounded()) * 2
            let h = Int((Double(nh) * factor / 2).rounded()) * 2
            add(w, h, " · \(Int(factor * 100))% nativa")
        }
        // Formatos comunes: 16:10, 16:9, 21:9, 4:3 y 5:4.
        for (w, h) in [(2560, 1600), (1920, 1200), (1680, 1050), (1440, 900), (1280, 800),
                       (3840, 2160), (2560, 1440), (1920, 1080), (1600, 900), (1366, 768), (1280, 720),
                       (3440, 1440), (2560, 1080),
                       (1600, 1200), (1024, 768), (1280, 1024)] {
            add(w, h, "")
        }
        return options
    }

    private func readConfigValue(_ key: String) -> String? {
        guard let url = configURL,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        for line in text.components(separatedBy: .newlines) {
            let parts = line.trimmingCharacters(in: .whitespaces)
                .split(separator: " ", omittingEmptySubsequences: true)
            if parts.count >= 3, parts[0].lowercased() == "set",
               parts[1].lowercased() == key.lowercased() {
                return String(parts[2]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
        }
        return nil
    }

    func refreshDisplayInfo() {
        if selectedResolution.isEmpty {
            let (nw, nh) = nativeResolution
            selectedResolution = "\(nw)x\(nh)"
        }
        if let current = readConfigValue("gxResolution") {
            currentResolutionText = "En Config.wtf ahora: \(current)"
        } else {
            currentResolutionText = "Sin gxResolution en Config.wtf (el juego usa su defecto)"
        }
    }

    /// Escribe líneas SET en WTF/Config.wtf conservando el resto, con
    /// respaldo .bak la primera vez. Aplicar con el juego cerrado: WoW
    /// reescribe Config.wtf al salir y pisaría el cambio.
    private func applyConfigSettings(_ settings: [(String, String)], success: String) {
        guard let folder = gameFolderURL else {
            status = "Elige primero la carpeta del juego"
            return
        }
        if isRunning {
            status = "Cierra WoW antes de aplicar: al salir reescribe Config.wtf y pisaría el cambio"
            return
        }
        let wtfDir = folder.appendingPathComponent("WTF", isDirectory: true)
        let url = wtfDir.appendingPathComponent("Config.wtf")
        do {
            try FileManager.default.createDirectory(at: wtfDir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: url.path) { backupOnce(url) }
            var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            for (key, value) in settings {
                let line = "SET \(key) \"\(value)\""
                let pattern = "(?im)^[ \t]*SET[ \t]+\(key)[ \t]+.*$"
                if let regex = try? NSRegularExpression(pattern: pattern) {
                    let range = NSRange(text.startIndex..., in: text)
                    if regex.firstMatch(in: text, range: range) != nil {
                        text = regex.stringByReplacingMatches(
                            in: text, range: range,
                            withTemplate: NSRegularExpression.escapedTemplate(for: line))
                        continue
                    }
                }
                if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
                text += line + "\n"
            }
            try text.write(to: url, atomically: true, encoding: .utf8)
            refreshDisplayInfo()
            status = success
        } catch {
            status = "No pude escribir Config.wtf: \(error.localizedDescription)"
        }
    }

    func applyDisplay() {
        let window: String
        let maximize: String
        switch displayMode {
        case "fullscreen": window = "0"; maximize = "0"
        case "windowed": window = "1"; maximize = "0"
        default: window = "1"; maximize = "1"
        }
        applyConfigSettings([
            ("gxResolution", selectedResolution),
            ("gxWindow", window),
            ("gxMaximize", maximize),
            ("gxAspect", "1"),
        ], success: "Resolución aplicada: \(selectedResolution). Abre el juego y comprueba que ya no se ve achatado.")
    }

    /// Calidad máxima segura: todo lo que el cliente permite sin inyectar
    /// DLLs ni tocar datos del juego. Sombras altas (lo que más FPS cuesta)
    /// y texturas en alto, no ultra, para no llenar los 2 GB del proceso.
    func applyMaxQuality() {
        applyConfigSettings([
            ("gxMultisample", "8"),
            ("textureFilteringMode", "5"),
            ("farclip", "1277"),
            ("horizonFarclipScale", "6"),
            ("environmentDetail", "2"),
            ("groundEffectDensity", "64"),
            ("groundEffectDist", "140"),
            ("particleDensity", "1"),
            ("weatherDensity", "3"),
            ("projectedTextures", "1"),
            ("specular", "1"),
            ("ffxGlow", "1"),
            ("ffxDeath", "1"),
            ("shadowMode", "2"),
            ("extShadowQuality", "5"),
            ("shadowTextureSize", "2048"),
            ("componentTextureLevel", "9"),
            ("worldBaseMip", "0"),
            ("baseMip", "0"),
            ("M2UseThreads", "1"),
            ("M2Faster", "0"),
            ("screenshotQuality", "10"),
        ], success: "Calidad máxima aplicada en Config.wtf (respaldo .bak si no existía). Si en ciudad bajan los FPS, baja sombras en el juego.")
    }


    // MARK: - ReShade (EXPERIMENTAL, inyección de DLL)
    //
    // OJO: esto rompe la regla de oro de MoBetta (nada inyectado, carpeta
    // del juego intacta). ReShade deja un d3d9.dll junto a Wow.exe y se
    // carga dentro del proceso: un anti-cheat puede marcarlo. Es opt-in,
    // viene apagado y se desinstala borrando sus archivos.
    // Versión fijada 6.4.1: la 6.5.x no compila shaders bajo Wine.

    private var reshadeDLL: URL? { gameFolderURL?.appendingPathComponent("d3d9.dll") }

    func refreshReShade() {
        reshadeInstalled = reshadeDLL.map {
            FileManager.default.fileExists(atPath: $0.path)
        } ?? false
    }

    private func windowsPath(_ url: URL) -> String {
        "Z:" + url.path.replacingOccurrences(of: "/", with: "\\")
    }

    /// Descarga verificada por SHA-256; nil si falla o no coincide.
    private func downloadVerified(_ urlString: String, sha256: String) -> Data? {
        guard let url = URL(string: urlString),
              let data = try? Data(contentsOf: url) else { return nil }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return hash == sha256 ? data : nil
    }

    /// Ejecuta /usr/bin/unzip y devuelve su salida estándar.
    private func unzipOutput(arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return data
        } catch {
            return nil
        }
    }

    func installReShade() {
        guard let folder = gameFolderURL, wowExeURL != nil else {
            status = "Elige primero la carpeta del juego con Wow.exe"
            return
        }
        if isRunning {
            status = "Cierra WoW antes de instalar ReShade"
            return
        }
        // Si ya hay un d3d9.dll (p. ej. de un pack HD), respaldo antes de pisarlo.
        if let dll = reshadeDLL, FileManager.default.fileExists(atPath: dll.path) {
            let backup = folder.appendingPathComponent("d3d9.dll.pre-reshade.bak")
            if !FileManager.default.fileExists(atPath: backup.path) {
                try? FileManager.default.copyItem(at: dll, to: backup)
            }
        }
        status = "Descargando ReShade 6.4.1 oficial y shaders…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            func fail(_ message: String) {
                DispatchQueue.main.async { self.status = message }
            }
            // 1) Setup oficial; dentro lleva ReShade32.dll como zip.
            guard let setup = self.downloadVerified(
                "https://reshade.me/downloads/ReShade_Setup_6.4.1.exe",
                sha256: "0b974b8263b4a96276b83e86736729197eaa967ca7b3014b6dbc342f25be21ef")
            else { fail("No pude descargar/verificar ReShade 6.4.1"); return }
            let setupURL = self.appSupport.appendingPathComponent("ReShade_Setup_6.4.1.exe")
            try? FileManager.default.createDirectory(at: self.appSupport, withIntermediateDirectories: true)
            try? setup.write(to: setupURL)
            guard let dllData = self.unzipOutput(arguments: ["-p", setupURL.path, "ReShade32.dll"]),
                  SHA256.hash(data: dllData).map({ String(format: "%02x", $0) }).joined()
                    == "f7f6739c2c3a8d3e346c9f1ac47c072e0bf694bdb0b2d0c90b82d69e56388548"
            else { fail("No pude extraer ReShade32.dll del instalador oficial"); return }
            // 2) Shaders: efectos estándar + SweetFX (CAS, Vibrance, SMAA).
            guard let standard = self.downloadVerified(
                "https://codeload.github.com/crosire/reshade-shaders/zip/fd0022170615ce0d8162d219bff07232fa6dd84f",
                sha256: "a3b110ba5118f3b944d74f0b0746c21280071d389ed98d615bf3c4b3a1778586"),
                  let sweetfx = self.downloadVerified(
                "https://codeload.github.com/CeeJayDK/SweetFX/zip/93ddf39b357f5da534ed6d34ba4ec8cc7dcfa361",
                sha256: "e1e1d6515d29c65fcf115c9692a1c5f91ffb8d9734e6871bcf67ac48588dbbce")
            else { fail("No pude descargar/verificar los shaders"); return }
            // 3) Compilador HLSL 32-bit, necesario bajo Wine.
            guard let compiler = self.downloadVerified(
                "https://github.com/The-Wineskin-Project/winetricks-archive-mirror/releases/download/d3dcompiler_47/d3dcompiler_47_32.dll",
                sha256: "2ad0d4987fc4624566b190e747c9d95038443956ed816abfd1e2d389b5ec0851")
            else { fail("No pude descargar/verificar d3dcompiler_47.dll"); return }

            do {
                try dllData.write(to: folder.appendingPathComponent("d3d9.dll"))
                try compiler.write(to: folder.appendingPathComponent("d3dcompiler_47.dll"))
                let shadersDir = folder.appendingPathComponent("reshade-shaders", isDirectory: true)
                let tempDir = self.appSupport.appendingPathComponent("reshade-tmp", isDirectory: true)
                try? FileManager.default.removeItem(at: tempDir)
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                for (data, name) in [(standard, "standard.zip"), (sweetfx, "sweetfx.zip")] {
                    let zipURL = tempDir.appendingPathComponent(name)
                    try data.write(to: zipURL)
                    _ = self.unzipOutput(arguments: ["-o", "-q", zipURL.path, "-d", tempDir.path])
                }
                // Fusionar Shaders/ y Textures/ de ambos paquetes.
                let fm = FileManager.default
                if let roots = try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil) {
                    for root in roots where root.hasDirectoryPath {
                        for sub in ["Shaders", "Textures"] {
                            let src = root.appendingPathComponent(sub, isDirectory: true)
                            guard fm.fileExists(atPath: src.path) else { continue }
                            let dst = shadersDir.appendingPathComponent(sub, isDirectory: true)
                            try fm.createDirectory(at: dst, withIntermediateDirectories: true)
                            if let items = try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) {
                                for item in items {
                                    let target = dst.appendingPathComponent(item.lastPathComponent)
                                    if fm.fileExists(atPath: target.path) {
                                        try? fm.removeItem(at: target)
                                    }
                                    try? fm.copyItem(at: item, to: target)
                                }
                            }
                        }
                    }
                }
                try? fm.removeItem(at: tempDir)
                let ini = """
                [GENERAL]
                EffectSearchPaths=.\\reshade-shaders\\Shaders\\**
                TextureSearchPaths=.\\reshade-shaders\\Textures\\**
                PresetPath=.\\wow-launcher-reshade.ini
                """
                try ini.write(to: folder.appendingPathComponent("ReShade.ini"),
                              atomically: true, encoding: .utf8)
                let preset = """
                [GENERAL]
                Techniques=ContrastAdaptiveSharpen@CAS.fx,Vibrance@Vibrance.fx,SMAA@SMAA.fx
                TechniqueSorting=ContrastAdaptiveSharpen@CAS.fx,Vibrance@Vibrance.fx,SMAA@SMAA.fx
                """
                try preset.write(to: folder.appendingPathComponent("wow-launcher-reshade.ini"),
                                 atomically: true, encoding: .utf8)
                let strongPreset = """
                [GENERAL]
                Techniques=ContrastAdaptiveSharpen@CAS.fx,LumaSharpen@LumaSharpen.fx,Deband@Deband.fx,Vibrance@Vibrance.fx,SMAA@SMAA.fx
                TechniqueSorting=ContrastAdaptiveSharpen@CAS.fx,LumaSharpen@LumaSharpen.fx,Deband@Deband.fx,Vibrance@Vibrance.fx,SMAA@SMAA.fx
                """
                try strongPreset.write(
                    to: folder.appendingPathComponent("wow-launcher-reshade-fuerte.ini"),
                    atomically: true, encoding: .utf8)
            } catch {
                fail("No pude instalar ReShade: \(error.localizedDescription)")
                return
            }
            DispatchQueue.main.async {
                self.refreshReShade()
                self.reshadeEnabled = self.reshadeInstalled
                self.status = self.reshadeInstalled
                    ? "ReShade instalado y activado. Juega y pulsa Inicio (fn+←) para el overlay."
                    : "Algo falló: no veo d3d9.dll en la carpeta del juego."
            }
        }
    }

    func uninstallReShade() {
        guard let folder = gameFolderURL else { return }
        if isRunning {
            status = "Cierra WoW antes de desinstalar ReShade"
            return
        }
        for name in ["d3d9.dll", "d3dcompiler_47.dll", "ReShade.ini", "ReShade.log",
                     "wow-launcher-reshade.ini", "wow-launcher-reshade-fuerte.ini",
                     "reshade-shaders"] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        // Restaurar un d3d9.dll previo si lo respaldamos.
        let backup = folder.appendingPathComponent("d3d9.dll.pre-reshade.bak")
        if FileManager.default.fileExists(atPath: backup.path), let dll = reshadeDLL {
            try? FileManager.default.moveItem(at: backup, to: dll)
        }
        reshadeEnabled = false
        refreshReShade()
        status = "ReShade desinstalado: carpeta del juego como antes."
    }

    // MARK: - Lanzar / matar

    private func wineEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["WINEPREFIX"] = prefixURL.path
        env["WINEDEBUG"] = "fixme-all"
        env["WINEDLLOVERRIDES"] = (reshadeEnabled && reshadeInstalled)
            ? "mscoree,mshtml=;d3d9=native,builtin;d3dcompiler_47=native"
            : "mscoree,mshtml="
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


            VStack(alignment: .leading, spacing: 6) {
                Text("Pantalla y gráficos").font(.headline)
                HStack {
                    Picker("Resolución", selection: $model.selectedResolution) {
                        ForEach(model.resolutionOptions, id: \.value) { option in
                            Text(option.label).tag(option.value)
                        }
                    }
                    .frame(maxWidth: 300)
                    Picker("Modo", selection: $model.displayMode) {
                        Text("Ventana maximizada").tag("maximized")
                        Text("Pantalla completa").tag("fullscreen")
                        Text("Ventana").tag("windowed")
                    }
                    .frame(maxWidth: 220)
                }
                HStack {
                    Button("Aplicar resolución") { model.applyDisplay() }
                    Button("Calidad máxima") { model.applyMaxQuality() }
                }
                Text(model.currentResolutionText)
                    .font(.caption).foregroundColor(.secondary)
                Text("Si se ve achatado, elige una resolución con el aspecto de tu pantalla (la nativa). Supersampling (125-200%) renderiza por encima y da nitidez real; úsalo en ventana maximizada. Aplica con el juego cerrado.")
                    .font(.caption).foregroundColor(.secondary)
            }


            VStack(alignment: .leading, spacing: 6) {
                Text("ReShade (experimental)").font(.headline)
                Toggle("Activar ReShade al jugar", isOn: $model.reshadeEnabled)
                    .disabled(!model.reshadeInstalled)
                HStack {
                    Button(model.reshadeInstalled ? "Reinstalar ReShade" : "Instalar ReShade 6.4.1") {
                        model.installReShade()
                    }
                    Button("Desinstalar") { model.uninstallReShade() }
                        .disabled(!model.reshadeInstalled)
                }
                Text("Inyecta un d3d9.dll en el juego: puede marcarlo el anti-cheat de tu servidor. Apagado por defecto y reversible con Desinstalar. Overlay en el juego: Inicio (fn+←).")
                    .font(.caption).foregroundColor(.secondary)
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
