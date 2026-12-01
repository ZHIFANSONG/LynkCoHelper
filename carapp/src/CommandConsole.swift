//
//  CommandConsole.swift
//  指令调试台：实车验证用。
//
//  为什么需要它：RWS / RHL / RCS / RFD 这些服务码是离线逆向出来的，
//  究竟哪条能在真车上生效，只能靠「发一条、看返回码」来判断。
//  正式按钮只显示「已发送 / 失败」，看不到 1000P004（参数不对）、
//  1000N001（服务码不存在）这种关键分流信息，所以单独做一页原样透出
//  HTTP 状态码 + 原始响应体。
//
//  设计原则：**只读现状 + 手动单发**，不做批量、不做循环，避免误触发。
//

import SwiftUI

// MARK: - 服务码全表

/// `GRIServiceIdType` 53 项（离线反汇编所得，见 carapp/PROTOCOL.md）
struct ServiceIdInfo: Identifiable, Hashable {
    let index: Int
    let code: String
    let note: String
    var id: Int { index }

    static let all: [ServiceIdInfo] = [
        .init(index: 0,  code: "RHL",   note: "闪灯鸣笛"),
        .init(index: 1,  code: "RWS_2", note: "车窗（新）"),
        .init(index: 2,  code: "RWS",   note: "车窗"),
        .init(index: 3,  code: "RDO",   note: "充电口盖开"),
        .init(index: 4,  code: "RDC",   note: "充电口盖关"),
        .init(index: 5,  code: "RDL_2", note: "关锁（新）"),
        .init(index: 6,  code: "RDL",   note: "关锁"),
        .init(index: 7,  code: "RDU_2", note: "解锁（新）"),
        .init(index: 8,  code: "RDU",   note: "解锁"),
        .init(index: 9,  code: "RTL",   note: "尾门？"),
        .init(index: 10, code: "RTU",   note: "尾门？"),
        .init(index: 11, code: "RLU",   note: "未知"),
        .init(index: 12, code: "ZAE",   note: "未知"),
        .init(index: 13, code: "PAE",   note: "未知"),
        .init(index: 14, code: "ZAD",   note: "未知"),
        .init(index: 15, code: "ZAP",   note: "未知"),
        .init(index: 16, code: "ZAG",   note: "未知"),
        .init(index: 17, code: "ZAS",   note: "未知"),
        .init(index: 18, code: "ZAJ",   note: "未知"),
        .init(index: 19, code: "ZAH",   note: "未知"),
        .init(index: 20, code: "ZAM",   note: "未知"),
        .init(index: 21, code: "ZAN",   note: "未知"),
        .init(index: 22, code: "ZAT",   note: "未知"),
        .init(index: 23, code: "PAB",   note: "未知"),
        .init(index: 24, code: "PAH",   note: "未知"),
        .init(index: 25, code: "PAI",   note: "未知"),
        .init(index: 26, code: "RES",   note: "未知"),
        .init(index: 27, code: "ZBA",   note: "未知"),
        .init(index: 28, code: "ZBB",   note: "未知"),
        .init(index: 29, code: "RQT",   note: "未知"),
        .init(index: 30, code: "RWR",   note: "未知"),
        .init(index: 31, code: "AVP",   note: "未知"),
        .init(index: 32, code: "HPP",   note: "未知"),
        .init(index: 33, code: "RPP",   note: "未知"),
        .init(index: 34, code: "ZAB",   note: "未知"),
        .init(index: 35, code: "RFD",   note: "后备箱？"),
        .init(index: 36, code: "RCE_2", note: "空调（新）"),
        .init(index: 37, code: "RCE",   note: "空调"),
        .init(index: 38, code: "RSH",   note: "未知"),
        .init(index: 39, code: "RSV",   note: "未知"),
        .init(index: 40, code: "RCC",   note: "预座椅加热"),
        .init(index: 41, code: "ZAF",   note: "未知"),
        .init(index: 42, code: "PAA",   note: "极速升温"),
        .init(index: 43, code: "PAP",   note: "未知"),
        .init(index: 44, code: "RSM",   note: "未知"),
        .init(index: 45, code: "PAC",   note: "未知"),
        .init(index: 46, code: "JOU",   note: "未知"),
        .init(index: 47, code: "RCS",   note: "充电启停"),
        .init(index: 48, code: "RCO",   note: "放电模式"),
        .init(index: 49, code: "ZAZ",   note: "未知"),
        .init(index: 50, code: "ZAU",   note: "未知"),
        .init(index: 51, code: "PAM",   note: "未知"),
        .init(index: 52, code: "ELS",   note: "未知"),
    ]
}

// MARK: - 调试台

struct CommandConsoleView: View {
    @ObservedObject var store: CarStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    /// 两条不同的业务域，path 不一样（这是充电指令最大的坑）
    private enum Domain: String, CaseIterable, Identifiable {
        case remote = "车控域"
        case charge = "充电域"
        var id: String { rawValue }
        var path: String {
            switch self {
            case .remote: return "/ms-remote-control/api/v1.0/remoteControl/control"
            case .charge: return "/ms-charge-manage/api/v1.0/charge/control"
            }
        }
    }

    private enum Cmd: String, CaseIterable, Identifiable {
        case start, stop, immediately
        var id: String { rawValue }
    }

    @State private var domain: Domain = .remote
    @State private var cmd: Cmd = .start
    @State private var serviceId = "RDU"
    @State private var paramKey = "door"
    @State private var paramValue = "all"
    @State private var extraJSON = ""
    @State private var sending = false
    @State private var result = ""
    @State private var statusText = ""
    @State private var statusOK = true

    private var payloadText: String {
        var sp: [[String: String]] = []
        if !paramKey.trimmingCharacters(in: .whitespaces).isEmpty {
            sp.append(["key": paramKey, "value": paramValue])
        }
        var body: [String: Any] = [
            "command": cmd.rawValue,
            "serviceId": serviceId.uppercased(),
            "setting": ["serviceParameters": sp],
        ]
        // 允许额外拼字段（例如空调的 operationScheduling）
        if let d = extraJSON.data(using: .utf8),
           let extra = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           !extra.isEmpty {
            for (k, v) in extra { body[k] = v }
        }
        guard let d = try? JSONSerialization.data(
                withJSONObject: body,
                options: [.prettyPrinted, .sortedKeys]),
              let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Palette.bg(scheme).ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        warnCard
                        formCard
                        payloadCard
                        sendButton
                        resultCard
                        Spacer(minLength: 20)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
                }
            }
            .navigationTitle("指令调试台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.brand)
                }
            }
        }
    }

    // MARK: 顶部提示

    private var warnCard: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.orange)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("会向真车下发指令")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.text(scheme))
                Text("单发、不重试。每条只发一次，看清楚返回码再决定下一步。")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.sub(scheme))
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.orange.opacity(0.10)))
    }

    // MARK: 表单

    private var formCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                label("业务域（path 会随之改变）")
                Picker("", selection: $domain) {
                    ForEach(Domain.allCases) { d in
                        Text(d.rawValue).tag(d)
                    }
                }
                .pickerStyle(.segmented)
                Text(domain.path)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(Palette.sub(scheme).opacity(0.75))
                    .lineLimit(2)

                Divider().overlay(Palette.line(scheme))

                label("command")
                Picker("", selection: $cmd) {
                    ForEach(Cmd.allCases) { c in
                        Text(c.rawValue).tag(c)
                    }
                }
                .pickerStyle(.segmented)

                Divider().overlay(Palette.line(scheme))

                label("serviceId")
                HStack(spacing: 8) {
                    TextField("RDU", text: $serviceId)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(size: 13, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.card2(scheme)))
                    Menu {
                        ForEach(ServiceIdInfo.all) { s in
                            Button("\(s.code)  ·  \(s.note)") {
                                serviceId = s.code
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.brand)
                            .padding(9)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Palette.card2(scheme)))
                    }
                }

                Divider().overlay(Palette.line(scheme))

                label("serviceParameters 单条")
                HStack(spacing: 8) {
                    TextField("key", text: $paramKey)
                        .autocorrectionDisabled()
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 9).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.card2(scheme)))
                    Text("=")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.sub(scheme))
                    TextField("value", text: $paramValue)
                        .autocorrectionDisabled()
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 9).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.card2(scheme)))
                }

                label("额外顶层字段（JSON，可空）")
                TextEditor(text: $extraJSON)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(height: 54)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Palette.card2(scheme)))
            }
        }
    }

    private func label(_ t: String) -> some View {
        Text(t)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Palette.sub(scheme))
    }

    // MARK: 报文预览

    private var payloadCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("将发送的报文")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.text(scheme))
                    Spacer()
                    Button {
                        UIPasteboard.general.string = payloadText
                        store.show("报文已复制", ok: true)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "doc.on.doc")
                            Text("复制")
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Palette.brand)
                    }
                    .buttonStyle(.plain)
                }
                Text(payloadText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Palette.sub(scheme))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: 发送

    private var sendButton: some View {
        Button {
            send()
        } label: {
            HStack(spacing: 6) {
                if sending {
                    ProgressView().tint(.white).scaleEffect(0.7)
                } else {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(sending ? "发送中…" : "单发一次")
                    .font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Palette.brand.opacity(sending ? 0.5 : 1)))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .disabled(sending)
    }

    // MARK: 结果

    private var resultCard: some View {
        Group {
            if result.isEmpty {
                EmptyView()
            } else {
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("返回")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Palette.text(scheme))
                            Spacer()
                            Text(statusText)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(statusOK ? Palette.brand : Color.orange)
                        }
                        Text(result)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Palette.sub(scheme))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(tip)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Palette.sub(scheme).opacity(0.8))
                    }
                }
            }
        }
    }

    /// 按 PROTOCOL.md 第六节的返回码分流规则给一句话建议
    private var tip: String {
        if result.contains("1000P004") {
            return "→ serviceId 合法，是参数键名或取值不对。换 key 再试。"
        }
        if result.contains("1000N001") {
            return "→ serviceId 可能不存在，或该车不支持。换相邻短码或换业务域。"
        }
        if statusText.contains("200") && result.contains("\"code\":\"0\"") == false {
            return "→ 看上面原始 code/msg，对照 PROTOCOL.md 的分流表。"
        }
        if result.contains("sessionId") || result.contains("\"code\" : \"0\"") {
            return "→ 已受理。等 2~3 秒观察车辆实际动作。"
        }
        return "→ 原始返回如上，未命中已知分流规则。"
    }

    private func send() {
        guard store.hasToken else {
            store.show("请先在设置里填入 accessToken", ok: false)
            return
        }
        var sp: [[String: String]] = []
        if !paramKey.trimmingCharacters(in: .whitespaces).isEmpty {
            sp.append(["key": paramKey, "value": paramValue])
        }
        var body: [String: Any] = [
            "command": cmd.rawValue,
            "serviceId": serviceId.uppercased(),
            "setting": ["serviceParameters": sp],
        ]
        if let d = extraJSON.data(using: .utf8),
           let extra = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           !extra.isEmpty {
            for (k, v) in extra { body[k] = v }
        }

        sending = true
        result = ""
        statusText = "发送中"
        Haptics.tap()

        CarApi.controlRaw(path: domain.path, payload: body, trace: { code, text in
            statusOK = (code >= 200 && code < 300)
            statusText = "HTTP \(code)"
            result = text.isEmpty ? "（空响应体）" : text
        }) { r in
            sending = false
            switch r {
            case .success:
                if result.isEmpty { statusText = "成功" }
                Haptics.success()
            case .failure(let e):
                statusOK = false
                if result.isEmpty {
                    statusText = e.code
                    result = e.message
                }
                Haptics.error()
            }
        }
    }
}
