import AcademyDeskCore
import SwiftUI

struct SettingsSheetView: View {
    @Bindable var settings: AppSettings
    var onClearCache: () -> Void
    var onKeyUpdated: () -> Void
    var onChooseFolder: () -> Void
    var onOpenFolderInFinder: () -> Void
    var onClose: () -> Void

    @State private var apiKeyInput: String = ""
    @State private var statusMessage: String = ""
    @State private var statusIsError: Bool = false

    private var hasUnsavedInput: Bool {
        !apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Настройки AcademyDesk")
                .font(.title3.weight(.semibold))

            Form {
                Section("Папка досок и формул") {
                    LabeledContent("Расположение") {
                        Text(settings.boardsFolderPath.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    HStack(spacing: 8) {
                        Button("Выбрать папку…") { onChooseFolder() }
                        Button("Открыть в Finder") { onOpenFolderInFinder() }
                    }
                }

                Section("API-ключ DeepSeek") {
                    LabeledContent("Статус") {
                        if settings.hasDeepSeekKey {
                            Label("Сохранён в Связке ключей", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Label("Не задан", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }

                    SecureField(
                        "Новый ключ",
                        text: $apiKeyInput,
                        prompt: Text(settings.hasDeepSeekKey ? "•••••••• (введите для замены)" : "sk-…")
                    )

                    HStack(spacing: 8) {
                        Button("Импортировать из MathAcademy Translator") {
                            if KeychainStore.importFromLocalMathAcademyTranslator() != nil {
                                settings.refreshKeyStatus()
                                statusMessage = "Ключ импортирован в Связку ключей."
                                statusIsError = false
                                onKeyUpdated()
                            } else {
                                statusMessage = "Не удалось найти ключ в локальном расширении."
                                statusIsError = true
                            }
                        }
                        if settings.hasDeepSeekKey {
                            Button("Удалить ключ", role: .destructive) {
                                KeychainStore.deleteDeepSeekKey()
                                settings.refreshKeyStatus()
                                statusMessage = "Ключ удалён."
                                statusIsError = false
                            }
                        }
                    }
                }

                Section("Параметры перевода") {
                    TextField("Модель", text: $settings.deepSeekModel)
                    TextField("Язык", text: $settings.targetLang)
                    LabeledContent("Кэш переводов") {
                        HStack(spacing: 10) {
                            Text("\(settings.cachedTranslationsCount) блоков")
                                .foregroundStyle(.secondary)
                            Button("Очистить…") {
                                onClearCache()
                                statusMessage = "Кэш очищен."
                                statusIsError = false
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(statusIsError ? .red : .green)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                if hasUnsavedInput {
                    Button("Отмена") { onClose() }
                        .keyboardShortcut(.cancelAction)
                    Button("Сохранить ключ") { saveKey() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Готово") { onClose() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 480)
    }

    private func saveKey() {
        let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if KeychainStore.saveDeepSeekKey(trimmed) {
            apiKeyInput = ""
            settings.refreshKeyStatus()
            statusMessage = "Ключ сохранён в Связке ключей."
            statusIsError = false
            onKeyUpdated()
        } else {
            statusMessage = "Не удалось сохранить ключ в Связке ключей."
            statusIsError = true
        }
    }
}
