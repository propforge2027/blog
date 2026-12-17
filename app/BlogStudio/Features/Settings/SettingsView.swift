import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    @State private var owner = ""
    @State private var repo = ""
    @State private var branch = ""
    @State private var siteBase = ""
    @State private var tokenInput = ""
    @State private var revealToken = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("仓库所有者", text: $owner)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("仓库名", text: $repo)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("分支", text: $branch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("站点地址（图片地址前缀）", text: $siteBase)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button {
                        store.settings = AppSettings(owner: owner, repo: repo, branch: branch, siteBase: siteBase)
                        store.saveSettings()
                        store.toast = "仓库设置已保存"
                    } label: {
                        Label("保存仓库设置", systemImage: "externaldrive")
                    }
                } header: {
                    Text("仓库")
                } footer: {
                    Text("默认指向 propforge2027/blog 的 main 分支。站点地址用于拼接图片 URL，留空则回退到 github.io 地址。")
                }

                Section {
                    HStack {
                        Group {
                            if revealToken {
                                TextField("github_pat_...", text: $tokenInput)
                            } else {
                                SecureField("github_pat_...", text: $tokenInput)
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))

                        Button {
                            revealToken.toggle()
                        } label: {
                            Image(systemName: revealToken ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.secondary(scheme))
                    }

                    Button {
                        store.saveToken(tokenInput)
                        store.toast = store.isConfigured ? "Token 已保存到钥匙串" : "已清除 Token"
                        if store.isConfigured {
                            Task { await store.refreshAll() }
                        }
                    } label: {
                        Label("保存 Token", systemImage: "key")
                    }

                    Button {
                        Task { await store.testConnection() }
                    } label: {
                        Label("测试连接", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .disabled(!store.isConfigured || store.busy)

                    if let status = store.connectionStatus {
                        Label {
                            Text(status).font(.footnote)
                        } icon: {
                            Image(systemName: status.contains("可读写") ? "checkmark.seal" : "exclamationmark.triangle")
                        }
                        .foregroundStyle(status.contains("可读写") ? Color.green : Color.orange)
                    }
                } header: {
                    Text("GitHub Token")
                } footer: {
                    Text("Token 只保存在本机钥匙串，不会写进代码或提交记录。")
                }

                Section {
                    Text(instructions)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary(scheme))
                        .lineSpacing(4)
                } header: {
                    Text("怎么创建 Token")
                }

                Section {
                    Button(role: .destructive) {
                        store.saveToken("")
                        tokenInput = ""
                    } label: {
                        Label("清除 Token", systemImage: "trash")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background(scheme))
            .navigationTitle("设置")
            .onAppear {
                owner = store.settings.owner
                repo = store.settings.repo
                branch = store.settings.branch
                siteBase = store.settings.siteBase
                tokenInput = store.token
            }
            .overlay {
                if store.busy { BusyOverlay() }
            }
            .storeFeedback()
        }
    }

    private var instructions: String {
        """
        1. 打开 github.com/settings/personal-access-tokens/new
        2. Token name 随便填，Expiration 选 90 天
        3. Repository access 选 Only select repositories，勾选 propforge2027/blog
        4. Repository permissions → Contents 设为 Read and write
        5. 生成后复制，回到这里粘贴并保存
        """
    }
}
