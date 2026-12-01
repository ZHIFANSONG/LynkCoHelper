//
//  ContentView.swift
//  主界面：按参考图一比一复刻
//    · 顶部：车名 + 展开箭头 ｜ 右侧 空调/锁/后备箱/P+车牌
//    · 大号续航数字 + 双色续航条
//    · 中部整块 3D 车模（可单指拖动旋转、双指缩放）
//    · 四个圆形按钮
//    · 短发条指示器
//    · 两张并排大卡片（充电/车位 ｜ 车内温度/预设温度）
//    · 「车窗微开 / 寻车」功能行
//    · 底部「预约」「钥匙」两行
//

import SwiftUI
import UIKit
import SceneKit

final class CarStore: ObservableObject {
    @Published var status = VehicleStatus()
    @Published var loading = false
    @Published var lastError: String?
    @Published var busyAction: String?
    @Published var toast: Toast?
    @Published var paintIndex = 0
    @Published var loaded = false

    private var timer: Timer?

    var paint: Color { paintOptions[min(paintIndex, paintOptions.count - 1)].color }
    var hasToken: Bool { !CarSession.shared.token.isEmpty }

    func refresh(silent: Bool = false) {
        guard hasToken else {
            lastError = "还没填 accessToken"
            return
        }
        if !silent { loading = true }
        CarApi.vehicleStatus { [weak self] r in
            guard let self = self else { return }
            self.loading = false
            switch r {
            case .success(let s):
                withAnimation(.easeOut(duration: 0.35)) { self.status = s }
                self.lastError = nil
                self.loaded = true
            case .failure(let e):
                self.lastError = e.message
                if !silent { self.show(e.message, ok: false) }
            }
        }
    }

    func startAutoRefresh() {
        stopAutoRefresh()
        let t = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.refresh(silent: true)
        }
        t.tolerance = 6
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopAutoRefresh() {
        timer?.invalidate()
        timer = nil
    }

    func run(_ name: String, _ payload: [String: Any], successText: String,
             onFailure: (() -> Void)? = nil) {
        guard hasToken else {
            show("请先在设置里填入 accessToken", ok: false)
            Haptics.error()
            return
        }
        busyAction = name
        CarApi.control(payload) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let res):
                self.busyAction = nil
                self.show(successText, ok: true)
                Haptics.success()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    CarApi.processResult(sessionID: res.sessionID) { d in
                        if let d = d { self.show(d, ok: true) }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.refresh(silent: true) }
                }
            case .failure(let e):
                self.busyAction = nil
                self.show(e.message, ok: false)
                Haptics.error()
                onFailure?()                       // ★ 预演动画回滚
            }
        }
    }

    func show(_ text: String, ok: Bool) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            toast = Toast(text: text, ok: ok)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            withAnimation(.easeOut(duration: 0.25)) {
                if self.toast?.text == text { self.toast = nil }
            }
        }
    }

    /// 充电指令下发（走 /ms-charge-manage 充电域，不是 /remoteControl）
    func runCharge(_ name: String, _ payload: [String: Any], successText: String,
                   onFailure: (() -> Void)? = nil) {
        guard hasToken else {
            show("请先在设置里填入 accessToken", ok: false)
            Haptics.error()
            return
        }
        busyAction = name
        CarApi.chargeControl(payload) { [weak self] r in
            guard let self = self else { return }
            switch r {
            case .success(let res):
                self.busyAction = nil
                self.show(successText, ok: true)
                Haptics.success()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    CarApi.processResult(sessionID: res.sessionID) { d in
                        if let d = d { self.show(d, ok: true) }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.refresh(silent: true) }
                }
            case .failure(let e):
                self.busyAction = nil
                self.show(e.message, ok: false)
                Haptics.error()
                onFailure?()                       // ★ 预演动画回滚
            }
        }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var store = CarStore()
    @State private var sceneModel: CarModel?
    @State private var showEnergy = false
    @State private var showFindCar = false
    @State private var showSettings = false

    /// 车模动作状态：由按钮驱动，3D 车模随之做出反应
    /// @StateObject 才能订阅 @Published（sunroofOpened 变化要刷新 tile subtitle）
    @StateObject private var carViewRef = CarViewModel()
    @State private var evMode = 0          // 0=百分比 1=剩余里程
    @State private var fuelMode = 0        // 0=百分比 1=剩余里程 2=剩余升数
    @State private var cloudCover = 0.3    // 云量 0..1，影响天空贴图与太阳强度

    private let accentBlue = Color(red: 0.16, green: 0.47, blue: 1.0)
    private let pageText = Color.white
    private let pageSubtext = Color.white.opacity(0.52)
    private let pageCard = Color(red: 0.085, green: 0.094, blue: 0.112)
    private let pageCardLight = Color(red: 0.12, green: 0.13, blue: 0.15)
    private let pageBackground = Color(red: 0.027, green: 0.031, blue: 0.040)

    /// UI 阶段：保留控件外观与模型反馈，不下发实车指令。
    private func uiPreview(_ message: String) {
        store.show(message, ok: true)
    }

    var body: some View {
        ZStack(alignment: .top) {
            // 全屏单一渐变：上深蓝→暮紫→地平线暖橙→近黑→页面底色。
            // 天空由页面渐变直接提供（SceneKit 背景透明），暖橙带位置对准车模地平线。
            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.010, green: 0.014, blue: 0.045), location: 0.00),
                    .init(color: Color(red: 0.045, green: 0.040, blue: 0.105), location: 0.14),
                    .init(color: Color(red: 0.135, green: 0.085, blue: 0.150), location: 0.26),
                    .init(color: Color(red: 0.400, green: 0.205, blue: 0.135), location: 0.36),
                    .init(color: Color(red: 0.130, green: 0.085, blue: 0.085), location: 0.46),
                    .init(color: Color(red: 0.050, green: 0.045, blue: 0.060), location: 0.58),
                    .init(color: pageBackground, location: 0.72),
                ],
                startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        carStage
                        VStack(spacing: 0) {
                            topBar
                            rangeBlock
                            Spacer(minLength: 0)
                        }
                    }
                    actionRow
                    pager
                    energyBars
                    bigCards
                    assistRow
                    listRows
                    Spacer(minLength: 34)
                }
            }
            .refreshable { store.refresh() }

            if let t = store.toast {
                ToastView(toast: t)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(9)
                    .allowsHitTesting(false)     // toast 只是提示，不挡下面的按钮
            }
        }
        .onAppear {
            let t = Prefs.token
            CarSession.shared.configure(token: t, deviceID: Prefs.deviceID)
            if sceneModel == nil,
               let u = Bundle.main.url(forResource: "cardata", withExtension: "bin") {
                sceneModel = CarModel.load(
                    binURL: u,
                    partsURL: Bundle.main.url(forResource: "carparts", withExtension: "json"))
            }
            store.refresh()
            store.startAutoRefresh()
        }
        .onDisappear { store.stopAutoRefresh() }
        .onChange(of: phase) { p in
            if p == .active {
                store.refresh(silent: true)
                store.startAutoRefresh()
                fetchCloud()
            } else {
                store.stopAutoRefresh()
            }
        }
        .onChange(of: store.status.latitude) { _ in fetchCloud() }
        // ★ 真实状态回流 → 车模姿势对齐（衔接：指令下发后 3 秒刷新回的状态、
        //   30 秒自动刷新、别处改的状态，车模都跟着回正，不再各演各的）
        .onChange(of: store.status.trunkOpen) { open in
            carViewRef.syncFromStatus(trunkOpen: open)
        }
        .onChange(of: store.status.doorOpenAny) { anyOpen in
            carViewRef.syncFromStatus(doorsOpen: anyOpen)
        }
        .sheet(isPresented: $showEnergy) {
            EnergyView(store: store).presentationDetents([.large])
        }
        .sheet(isPresented: $showFindCar) {
            FindCarView(store: store).presentationDetents([.large])
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(store: store).presentationDetents([.large])
        }
        .preferredColorScheme(.dark)
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                Haptics.tap()
                showSettings = true
            } label: {
                HStack(spacing: 6) {
                    Text("领克 07 EM-P")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(pageText)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(pageSubtext)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            HStack(spacing: 17) {
                statusIcon(store.status.preClimateActive ? "fan.fill" : "fan",
                           on: store.status.preClimateActive,
                           dim: !store.status.preClimateActive)
                statusIcon(store.status.doorLocked ? "lock.fill" : "lock.open.fill",
                           on: false, dim: true)
                statusIcon(store.status.trunkOpen ? "car.side.rear.open" : "car.side.rear",
                           on: false, dim: true)
                Text("P")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(pageSubtext)
                Text("浙A·L07K")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(pageSubtext)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
    }

    private func statusIcon(_ name: String, on: Bool, dim: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .regular))
            .foregroundStyle(on ? Palette.brand : pageSubtext.opacity(dim ? 0.85 : 1))
    }

    // MARK: 续航大数字

    private var rangeBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Haptics.tap()
                uiPreview("能源详情仅作界面预览")
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .lastTextBaseline, spacing: 7) {
                        Text(store.loaded ? String(format: "%.0f", store.status.totalRange) : "—")
                            .font(.system(size: 54, weight: .light, design: .rounded))
                            .foregroundStyle(pageText)
                            .contentTransition(.numericText())
                            .animation(.easeOut(duration: 0.4), value: store.status.totalRange)
                        Text("km")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(pageSubtext)
                            .padding(.bottom, 7)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.14))
                            Capsule()
                                .fill(LinearGradient(colors: [Palette.brand, Color(red: 0.12, green: 0.88, blue: 0.47)], startPoint: .leading, endPoint: .trailing))
                                .frame(width: store.loaded ? max(4, geo.size.width * min(1, max(0, store.status.chargeLevel / 100))) : geo.size.width * 0.48)
                        }
                    }
                    .frame(width: 158, height: 4)
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 7) {
                Circle()
                    .fill(store.lastError == nil ? Palette.brand : Color.orange)
                    .frame(width: 4, height: 4)
                Text(store.loading ? "正在同步" : (store.lastError == nil ? "车辆状态已同步" : "等待车辆数据"))
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(pageSubtext.opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 15)
    }

    // MARK: 3D 车模（可拖动）

    // MARK: 天气云量（open-meteo 免费，按车辆位置取，失败回落默认值）
    private func fetchCloud() {
        let lat = store.status.latitude, lon = store.status.longitude
        guard lat != 0 || lon != 0 else { return }
        let s = String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=cloud_cover", lat, lon)
        guard let url = URL(string: s) else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cur = obj["current"] as? [String: Any],
                  let cc = cur["cloud_cover"] as? Double else { return }
            DispatchQueue.main.async {
                cloudCover = min(1, max(0, cc / 100.0))
            }
        }.resume()
    }

    private var carStage: some View {
        ZStack(alignment: .bottomLeading) {
            // 天空与地平线由 body 的全屏渐变直接透出（SceneKit 背景透明），不再另铺渐变

            if let m = sceneModel {
                SceneKitCarView(model: m, paint: store.paint, ref: carViewRef,
                                lat: store.status.latitude, lon: store.status.longitude,
                                cloud: cloudCover)
                    .padding(.top, 122)
                    .allowsHitTesting(true)
                    .transition(.opacity)
            } else {
                ProgressView().tint(pageSubtext)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            paintChip
                .padding(.leading, 22)
                .padding(.bottom, 16)
        }
        .frame(height: min(500, UIScreen.main.bounds.height * 0.50))
        .clipped()
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.45), value: sceneModelLoaded)
    }

    private var sceneModelLoaded: Bool { sceneModel != nil }

    private var paintChip: some View {
        Button {
            Haptics.tap()
            store.paintIndex = (store.paintIndex + 1) % paintOptions.count
        } label: {
            HStack(spacing: 5) {
                Circle().fill(store.paint).frame(width: 11, height: 11)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                Text(paintOptions[store.paintIndex].name)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(pageSubtext)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.06)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.07), lineWidth: 0.6))
        }
        .buttonStyle(PressableButtonStyle())
    }

    // MARK: 四个圆按钮

    private var actionRow: some View {
        HStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { index in
                Group {
                    if index == 0 { lockAction }
                    else if index == 1 { energyAction }
                    else if index == 2 { trunkAction }
                    else { findCarAction }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    private var lockAction: some View {
        CircleAction(
            title: store.status.doorLocked ? "解锁" : "关锁",
            icon: store.status.doorLocked ? "lock.open" : "lock",
            tint: Palette.brand, busy: false, filled: false
        ) { uiPreview("锁车控件 · UI 预览") }
    }

    private var energyAction: some View {
        CircleAction(title: "能源", icon: "bolt", tint: accentBlue,
                     busy: false, filled: false) {
            uiPreview("能源控件 · UI 预览")
        }
    }

    private var trunkAction: some View {
        CircleAction(title: "后备箱", icon: "car.side.rear.open",
                     tint: Palette.brand, busy: false, filled: false) {
            carViewRef.setTrunk(open: !carViewRef.trunkOpened)
            uiPreview("后备箱 · 仅模型演示")
        }
    }

    private var findCarAction: some View {
        CircleAction(title: "寻车", icon: "light.beacon.max",
                     tint: Palette.brand, busy: false, filled: false) {
            carViewRef.flash()
            uiPreview("寻车 · 仅灯光演示")
        }
    }

    private var pager: some View {
        HStack(spacing: 5) {
            Capsule().fill(Color.white.opacity(0.75)).frame(width: 18, height: 3)
            Circle().fill(Color.white.opacity(0.18)).frame(width: 3, height: 3)
            Circle().fill(Color.white.opacity(0.18)).frame(width: 3, height: 3)
        }
        .padding(.top, 14)
    }

    // MARK: 电量/油量双横条（参考图 2：点击切换显示模式）

    private var energyBars: some View {
        VStack(spacing: 10) {
            energyBar(
                icon: "bolt.fill", tint: accentBlue, title: "电量",
                value: store.loaded
                    ? (evMode == 0 ? String(format: "%.0f%%", store.status.chargeLevel)
                                  : String(format: "%.0f km", store.status.distanceToEmpty))
                    : "—",
                fraction: store.status.chargeLevel / 100,
                dot: store.status.chargeStatus == 1 ? accentBlue : Color.white.opacity(0.35)) {
                evMode = (evMode + 1) % 2
            }
            energyBar(
                icon: "fuelpump.fill", tint: Palette.brand, title: "油量",
                value: store.loaded
                    ? (fuelMode == 0 ? String(format: "%.0f%%", store.status.fuelLevelPct)
                          : fuelMode == 1 ? String(format: "%.0f km", store.status.fuelRange)
                          : String(format: "%.1f L", store.status.fuelLevel))
                    : "—",
                fraction: store.status.fuelLevelPct / 100,
                dot: Palette.brand) {
                fuelMode = (fuelMode + 1) % 3
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    /// 一条横向能源条：左图标+标题，右数值+状态点，底部细进度线；点击切换显示模式
    private func energyBar(icon: String, tint: Color, title: String,
                           value: String, fraction: Double, dot: Color,
                           onTap: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            onTap()
        } label: {
            VStack(spacing: 9) {
                HStack(spacing: 9) {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 18)
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(pageText.opacity(0.86))
                    Spacer()
                    Text(value)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(pageText)
                        .contentTransition(.numericText())
                    Circle().fill(dot).frame(width: 3.5, height: 3.5)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(tint.opacity(0.9))
                            .frame(width: max(3, geo.size.width * min(1, max(0, fraction))))
                    }
                }
                .frame(height: 3)
                .animation(.easeOut(duration: 0.5), value: fraction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(pageCard))
        }
        .buttonStyle(PressableButtonStyle())
    }

    // MARK: 两张并排大卡（电量已上移为 energyBars，这里保留温度与总里程）

    private var bigCards: some View {
        HStack(spacing: 12) {
            BigCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(store.loaded ? String(format: "%.1f", store.status.interiorTemp) : "—")
                                    .font(.system(size: 36, weight: .light, design: .rounded))
                                Text("°")
                                    .font(.system(size: 17, weight: .light))
                                    .foregroundStyle(pageSubtext)
                            }
                            Text("车内温度")
                                .font(.system(size: 12))
                                .foregroundStyle(pageSubtext)
                        }
                        Spacer()
                        Button {
                            Haptics.tap()
                            uiPreview("空调控件 · UI 预览")
                        } label: {
                            ZStack {
                                Circle().fill(accentBlue).frame(width: 40, height: 40)
                                Image(systemName: "fan")
                                    .font(.system(size: 18, weight: .regular))
                                    .foregroundStyle(.white)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 22)
                    Text(store.loaded ? String(format: "总里程 %.0f km", store.status.odometer) : "—")
                        .font(.system(size: 13))
                        .foregroundStyle(pageText.opacity(0.82))
                }
                .foregroundStyle(pageText)
                .frame(height: 122)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
    }

    // MARK: 辅助功能入口（UI 阶段）

    private var assistRow: some View {
        HStack(spacing: 0) {
            Button {
                uiPreview("车窗功能 · UI 预览")
            } label: {
                Label("车窗状态", systemImage: "rectangle.split.3x1")
                    .font(.system(size: 14, weight: .regular))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                carViewRef.toggleSunroof()
                uiPreview("天窗 · 仅模型演示")
            } label: {
                Label("天窗", systemImage: "sun.max")
                    .font(.system(size: 14, weight: .regular))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(pageText.opacity(0.88))
        .padding(.horizontal, 20)
        .frame(height: 64)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(pageCard))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    // MARK: 底部两行

    private var listRows: some View {
        VStack(spacing: 0) {
            ListRow(icon: "clock", title: "预约",
                    value: store.status.chargeStatus == 1 ? "正在充电" : "未预约") {}
            Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 50)
            ListRow(icon: "key.fill", title: "钥匙",
                    value: store.hasToken ? "已连接" : "未连接") {
                showSettings = true
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(pageCard)
        )
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }
}

// MARK: - 组件

/// 圆形操作按钮（参考图那种：无底色圆 + 图标 + 下方说明）
struct CircleAction: View {
    let title: String
    let icon: String
    let tint: Color
    let busy: Bool
    let filled: Bool
    var action: () -> Void

    @State private var pressed = false

    var body: some View {
        Button {
            Haptics.tap()
            withAnimation(.spring(response: 0.2, dampingFraction: 0.55)) { pressed = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { pressed = false }
            }
            action()
        } label: {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(filled ? tint.opacity(0.22) : Color(red: 0.105, green: 0.115, blue: 0.135))
                        .frame(width: 62, height: 62)
                    if busy {
                        ProgressView().progressViewStyle(.circular)
                            .tint(filled ? tint : Color.white)
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 25, weight: .light))
                            .foregroundStyle(filled ? tint : Color.white.opacity(0.88))
                    }
                }
                .scaleEffect(pressed ? 0.92 : 1.0)
                .accessibilityLabel(title)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

struct BigCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(red: 0.085, green: 0.094, blue: 0.112))
            )
    }
}

struct FunctionTile: View {
    let icon: String
    let title: String
    let subtitle: String
    let busy: Bool
    var action: () -> Void

    @State private var pressed = false

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.52))
                }
                Spacer()
                if busy { ProgressView().scaleEffect(0.6) }
                else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.38))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(red: 0.085, green: 0.094, blue: 0.112))
            )
            .opacity(pressed ? 0.8 : 1.0)                    // ★ 按压反馈
            .scaleEffect(pressed ? 0.98 : 1.0)
        }
        .buttonStyle(PressableButtonStyle())
    }
}

/// 按压缩放 ButtonStyle：按下缩到 0.97，松手弹回（卡片/行通用）
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

struct ListRow: View {
    let icon: String
    let title: String
    let value: String
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 26)
                Text(title)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.white)
                Spacer()
                Text(value)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.52))
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.32))
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
        }
        .buttonStyle(PressableButtonStyle())
    }
}

// MARK: - 车模动作桥

/// 让 SwiftUI 按钮能驱动 SCNView 里的门/尾门/天窗/闪灯动画
final class CarViewModel: ObservableObject {
    fileprivate weak var view: CarSceneView?
    @Published fileprivate(set) var sunroofOpened = false
    @Published fileprivate(set) var trunkOpened = false
    private var doorsOpen = false
    private var trunkOpen = false

    func attach(_ v: CarSceneView) { view = v }

    func setDoors(open: Bool) {
        doorsOpen = open
        view?.setDoors(open: open)
    }
    func setTrunk(open: Bool) {
        trunkOpen = open
        trunkOpened = open
        view?.setTrunk(open: open)
    }
    func toggleSunroof() {
        sunroofOpened.toggle()
        view?.setSunroof(open: sunroofOpened)
    }
    func flash() { view?.flashLights() }

    /// 真实车辆状态回流：把车模姿势拉回与实际一致（避免预演动画与实车脱节）
    /// 与手动 set 的区别：状态没变就不动（不抢正在播的动画）。
    func syncFromStatus(doorsOpen: Bool? = nil, trunkOpen: Bool? = nil) {
        if let d = doorsOpen, d != self.doorsOpen {
            self.doorsOpen = d
            view?.setDoors(open: d)
        }
        if let t = trunkOpen, t != self.trunkOpen {
            self.trunkOpen = t
            view?.setTrunk(open: t)
        }
    }

    /// 指令失败回滚：按钮点了先预演，网关报错就把动画退回去
    func rollback(doorsOpen: Bool? = nil, trunkOpen: Bool? = nil, sunroofOpen: Bool? = nil) {
        if let d = doorsOpen { setDoors(open: d) }
        if let t = trunkOpen { setTrunk(open: t) }
        if let s = sunroofOpen {
            sunroofOpened = s
            view?.setSunroof(open: s)
        }
    }
}

// MARK: - SceneKit 包装

struct SceneKitCarView: UIViewRepresentable {
    let model: CarModel
    let paint: Color
    let ref: CarViewModel
    var lat: Double = 0
    var lon: Double = 0
    var cloud: Double = 0.3

    func makeUIView(context: Context) -> CarSceneView {
        let v = CarSceneView(frame: .zero)
        v.load(model, paint: UIColor(paint))
        v.startTurntable(false)
        v.applyEnvironment(lat: lat, lon: lon, cloud: cloud)
        ref.attach(v)
        return v
    }

    func updateUIView(_ uiView: CarSceneView, context: Context) {
        uiView.setPaint(UIColor(paint))
        uiView.applyEnvironment(lat: lat, lon: lon, cloud: cloud)
    }
}
