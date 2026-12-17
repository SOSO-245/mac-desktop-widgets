import SwiftUI

struct ConnectionView: View {
    @ObservedObject var monitor: MonitorCoordinator
    @State private var endpoint: String
    @State private var dashboard: String
    @State private var secret = ""
    @State private var replaceSecret = false
    @State private var message = ""
    init(monitor: MonitorCoordinator) {
        self.monitor = monitor
        _endpoint = State(initialValue: monitor.settings.endpoint)
        _dashboard = State(initialValue: monitor.dashboard)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("监测来源与连接").font(.headline)
            Picker("数据来源", selection: Binding(get: { monitor.source }, set: { monitor.selectSource($0) })) {
                ForEach(MonitorSource.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .onChange(of: monitor.source) { _, _ in
                endpoint = monitor.settings.endpoint; dashboard = monitor.dashboard
                secret = ""; replaceSecret = false; message = ""
            }
            Text("直接连接旁路由，为桌面卡片提供数据。").foregroundStyle(.secondary)
            Form {
                TextField("控制接口",text:$endpoint)
                TextField("管理网页（可选）",text:$dashboard)
                SecureField("控制密钥（留空沿用）",text:$secret)
                Toggle("替换已保存密钥",isOn:$replaceSecret)
            }.textFieldStyle(.roundedBorder)
            Text("密钥保存在本机钥匙串。网页地址中的 /ui/ 和查询参数无需填写。")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("保存并连接") {
                    do {
                        var new = monitor.settings; new.endpoint = endpoint
                        try monitor.save(new, secret: (!secret.isEmpty || replaceSecret) ? secret : nil, dashboard: dashboard)
                        secret = ""; replaceSecret = false; message = "已保存"
                    } catch { message = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
                Text(message).foregroundStyle(.secondary)
            }
            Label(monitor.snapshot.connectionState,systemImage:monitor.snapshot.isConnected ? "checkmark.circle.fill" : "wifi.exclamationmark")
                .foregroundStyle(monitor.snapshot.isConnected ? Color.mint : Color.secondary)
            #if UNIFIED_DESK
            Toggle("启动时尝试恢复当前连接", isOn: Binding(
                get: { monitor.restoreOnLaunch && endpoint == monitor.settings.endpoint },
                set: { monitor.setRestoreOnLaunch($0) }
            ))
            .disabled(endpoint != monitor.settings.endpoint || (try? ConnectionSettings.normalized(endpoint)) == nil)
            Text("仅记住当前来源和已保存地址的选择。macOS 仍可能询问，取消或拒绝后自动关闭。")
                .font(.caption).foregroundStyle(.secondary)
            if monitor.needsAccess {
                Button("授权读取已存密钥并重试") { monitor.retryAccess() }
                    .disabled((try? ConnectionSettings.normalized(endpoint)) != monitor.settings.endpoint)
                Text("新填写的密钥只供桌面工具箱使用，不修改原独立卡片的钥匙串项目。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #endif
            if !monitor.subscriptions.isEmpty {
                Picker("展示套餐",selection:Binding(get:{monitor.settings.provider},set:{monitor.chooseProvider($0)})) {
                    Text("自动跟随当前节点").tag("")
                    ForEach(monitor.subscriptions,id:\.self) { Text($0).tag($0) }
                }
            }
            Divider()
            Picker("套餐定时刷新", selection: Binding(get: { monitor.subscriptionRefreshInterval }, set: { monitor.setSubscriptionRefreshInterval($0) })) {
                ForEach(SubscriptionRefreshPolicy.intervals, id: \.self) { Text(SubscriptionRefreshPolicy.title($0)).tag($0) }
            }
            #if UNIFIED_DESK
            .disabled((try? ConnectionSettings.normalized(endpoint)) != monitor.settings.endpoint)
            #endif
            HStack {
                Button(monitor.subscriptionRefreshing ? "正在刷新套餐…" : "立即刷新套餐") { monitor.refreshSubscription() }
                    .disabled(monitor.subscriptionRefreshing || !monitor.snapshot.isConnected)
                Text(monitor.subscriptionRefreshMessage).font(.callout).foregroundStyle(.secondary)
            }
            #if UNIFIED_DESK
            Text("定时刷新默认关闭，按来源和已保存的地址分别设置。开启后到期即请求控制器更新当前匹配的订阅，遮挡时仍执行。立即刷新仅请求一次。")
                .font(.callout).foregroundStyle(.secondary)
            #else
            Text("应用运行时更新当前匹配的订阅用量、到期时间和节点列表；不主动切换节点。隐藏卡片后仍执行，休眠错过的更新在恢复连接后补做。")
                .font(.callout).foregroundStyle(.secondary)
            #endif
            Spacer(minLength:0)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct NodePickerView: View {
    @ObservedObject var monitor: MonitorCoordinator
    @State private var search = ""
    var nodes: [String] {
        let all = monitor.proxies[monitor.settings.group]?["all"] as? [String] ?? []
        return all.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
    }
    var current: String? { monitor.proxies[monitor.settings.group]?["now"] as? String }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("切换节点",systemImage:"arrow.left.arrow.right").font(.title2.bold())
                Spacer()
                Button("刷新") { monitor.refresh() }
            }
            Picker("策略组",selection:Binding(get:{monitor.settings.group},set:{monitor.chooseGroup($0)})) {
                if !monitor.groups.contains(monitor.settings.group) { Text(monitor.settings.group).tag(monitor.settings.group) }
                ForEach(monitor.groups,id:\.self) { Text($0).tag($0) }
            }.disabled(monitor.switching)
            Text("只切换当前选中的策略组；已有连接会自然结束。").font(.callout).foregroundStyle(.secondary)
            TextField("搜索节点或分组",text:$search).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing:6) {
                    ForEach(nodes,id:\.self) { name in
                        HStack {
                            Image(systemName:name == current ? "checkmark.circle.fill" : "circle").foregroundStyle(name == current ? Color.mint : Color.secondary)
                            VStack(alignment:.leading,spacing:4) {
                                Text(name).font(.system(size:14,weight:.medium))
                                if let leaf = NikkiData.leaf(name,proxies:monitor.proxies), leaf != name {
                                    Text(leaf).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let delay = monitor.nodeDelay(name) {
                                Text("\(delay) ms").foregroundStyle(.mint).monospacedDigit()
                            }
                            if let target = monitor.delayTarget(name) {
                                Button(monitor.testingTarget == target ? "测速中" : "测速") { monitor.testNode(name) }
                                    .disabled(monitor.testingTarget != nil || monitor.switching || !monitor.snapshot.isConnected)
                            }
                            Button(name == current ? "已选" : "切换") { monitor.select(node:name) }
                                .disabled(name == current || monitor.switching || !monitor.snapshot.isConnected)
                        }.padding(10).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
                    }
                }
            }
            if !monitor.nodeTestMessage.isEmpty {
                Text(monitor.nodeTestMessage).font(.callout).foregroundStyle(.secondary)
            }
            Text(monitor.actionMessage.isEmpty ? monitor.snapshot.connectionState : monitor.actionMessage)
                .font(.callout).foregroundStyle(.secondary).lineLimit(2)
        }.padding(22).frame(width:590,height:500).preferredColorScheme(.dark)
    }
}

