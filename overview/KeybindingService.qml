import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../orbit" as Orbit
import "../gallery" as GalleryMod
import "../arrangements" as ArrangementsMod
import "WorkspaceBarConfig.js" as WorkspaceBarConfig

Item {
    id: root

    // Injected by Omarchy's service loader.
    property var shell: null
    property var manifest: null
    property string appliedMode: ""
    property bool restoring: false
    property bool destroying: false
    property string bindingOwner: ""

    // Omarchy loads only one panel/overlay/menu entry point per plugin and
    // prefers the panel. Host Orbit here so its GlobalShortcuts are always
    // registered alongside the shortcut service.
    Orbit.Overlay {
        shell: root.shell
        manifest: root.manifest
    }

    // Never queue a callback that captures this service. The host destroys and
    // recreates all plugin entry points during a hot reload; an owned Timer is
    // cancelled with this object, while a queued method callback can
    // survive long enough to call into an invalid QML context.
    Timer {
        id: applyBindingsTimer
        interval: 0
        repeat: false
        onTriggered: {
            if (!root.destroying)
                root.applyBindings();
        }
    }

    // 绑定随配置文件加载(见 ConfigBinds.qml), 一次配置重载后无需重装; 这里只在外部
    // 重载后重新核对文件与当前模式是否一致, 避免服务停留在旧的 appliedMode。
    Timer {
        id: reapplyAfterReload
        interval: 250
        repeat: false
        onTriggered: root.applyBindings()
    }

    // 自己触发的配置重载同样会发出 configreloaded。守护期内忽略该事件, 否则服务会
    // 反复进入重装流程并拖住 Quickshell 事件循环; 守护期结束后到达的才是外部重载,
    // 仍然触发重新核对。
    Timer {
        id: bindingApplyGuard
        interval: 750
        repeat: false
    }

    // The only key expressions installed below belong to this plugin. Never
    // add a generic SUPER+key observer: it cannot distinguish a standalone
    // Super release from a user shortcut such as Ctrl+Super+V.
    function configuredMode() {
        return WorkspaceBarConfig.configuredOverviewMode(root.shell);
    }

    function migrateLegacyDuplicateWidget() {
        const legacyConfig = WorkspaceBarConfig.legacyShellConfig(root.shell);
        if (!legacyConfig || typeof root.shell.mutateShellConfig !== "function")
            return;
        const configCopy = JSON.parse(JSON.stringify(legacyConfig));
        if (WorkspaceBarConfig.removeDuplicateNativeWidget(configCopy)) {
            root.shell.mutateShellConfig(function(config) {
                WorkspaceBarConfig.removeDuplicateNativeWidget(config);
            });
        }
    }

    // Workspace numbers and the overview navigation chords are the only normal
    // bindings this plugin owns. Do not install generic SUPER+key observers:
    // Hyprland cannot associate an unbind with its original owner, so those
    // observers can interfere with user-defined shortcuts.
    function workspaceNumberCommands(optimized) {
        const commands = [];
        for (let slot = 1; slot <= 10; ++slot) {
            const keycode = slot + 9;
            commands.push(`hl.unbind("SUPER + code:${keycode}")`);
            if (optimized) {
                commands.push(`hl.bind("SUPER + code:${keycode}", hl.dsp.global("quickshell:workspaceSlot${slot}"), { description = "Overview workspace slot ${slot}" })`);
            } else {
                commands.push(`hl.bind("SUPER + code:${keycode}", hl.dsp.focus({ workspace = "${slot}" }), { description = "Switch to workspace ${slot}" })`);
            }
        }
        return commands;
    }

    function bindingScript(optimized, ownerToken) {
        const commands = [
            'hl.layer_rule({ match = { namespace = "^quickshell:overview$" }, no_anim = true, animation = "none" })',
            'hl.layer_rule({ match = { namespace = "^(omarchy-super-switcher|omarchy-orbit-handoff)$" }, no_anim = true, animation = "none" })',
            // These are the plugin's own expressions. Do not add unrelated
            // user shortcuts here; unbind has no owner information.
            'hl.unbind("ALT + TAB")',
            'hl.unbind("ALT + SHIFT + TAB")',
            'hl.unbind("SUPER + SUPER_L")',
            'hl.unbind("SUPER + SUPER_R")',
            'hl.unbind("SUPER + TAB")',
            'hl.unbind("SUPER + SHIFT + TAB")'
        ];
        // This local customization deliberately does not bind standalone Super.
        // Super+Tab still opens and cycles the overview; releasing Super commits.
        commands.push('hl.bind("ALT + TAB", hl.dsp.global("omarchy-super-switcher:next"), { repeating = true, description = "Orbit next window" })');
        commands.push('hl.bind("ALT + SHIFT + TAB", hl.dsp.global("omarchy-super-switcher:previous"), { repeating = true, description = "Orbit previous window" })');
        commands.push('hl.bind("SUPER + TAB", hl.dsp.global("quickshell:overviewNext"), { description = "Overview workspace next" })');
        commands.push('hl.bind("SUPER + SHIFT + TAB", hl.dsp.global("quickshell:overviewPrev"), { description = "Overview workspace previous" })');
        commands.push('hl.bind("SUPER + SUPER_L", hl.dsp.global("quickshell:overviewCommit"), { release = true, description = "Overview workspace commit" })');
        commands.push('hl.bind("SUPER + SUPER_R", hl.dsp.global("quickshell:overviewCommit"), { release = true, description = "Overview workspace commit" })');
        commands.push(`_G.superSwitcherBindingOwner = "${ownerToken}"`);
        // Native mode does not own Win+number. Never unbind or recreate those
        // keys there; they may be user-defined rather than Omarchy defaults.
        return optimized
            ? commands.concat(root.workspaceNumberCommands(true)).join("; ")
            : commands.join("; ");
    }

    function applyBindings() {
        if (root.destroying || !root.shell)
            return;
        root.migrateLegacyDuplicateWidget();
        const mode = root.configuredMode();
        if (mode === "") {
            if (root.appliedMode !== "") {
                root.restoreBindings();
                root.appliedMode = "";
            }
            return;
        }
        if (root.appliedMode === mode)
            return;
        root.restoring = false;
        // 令牌写进配置节: 同一模式每次生成相同内容, 才不会在重载后再次触发重载。
        root.bindingOwner = "config:" + mode;
        bindingApplyGuard.restart();
        configBinds.apply("keybindings",
            root.bindingScript(mode === "legacy", root.bindingOwner));
        root.appliedMode = mode;
    }

    function scheduleApplyBindings() {
        if (!root.destroying)
            applyBindingsTimer.restart();
    }

    // 收回按键 = 清空本插件的配置节并重载配置: Omarchy 默认绑定(含用户自己的
    // Super+数字)随配置加载恢复, 比在这里重写一份默认值更忠实。
    function restoreBindings() {
        if (root.restoring)
            return;
        root.restoring = true;
        bindingApplyGuard.restart();
        configBinds.apply("keybindings", null);
    }

    Component.onCompleted: root.scheduleApplyBindings()
    onShellChanged: root.scheduleApplyBindings()

    Connections {
        target: root.shell
        ignoreUnknownSignals: true
        function onBarConfigChanged() {
            root.scheduleApplyBindings();
        }
        function onShellConfigChanged() {
            root.scheduleApplyBindings();
        }
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (event?.name !== "configreloaded")
                return;
            if (bindingApplyGuard.running)
                return;
            root.appliedMode = "";
            root.restoring = false;
            reapplyAfterReload.restart();
        }
    }

    Component.onDestruction: {
        root.destroying = true;
        applyBindingsTimer.stop();
        reapplyAfterReload.stop();
        bindingApplyGuard.stop();
        // 宿主热重载会立刻重建本服务并重写同一节; 延后确认插件确实不再启用再收回按键。
        if (root.appliedMode !== "")
            configBinds.scheduleRestore("keybindings");
    }
    // Workspace Gallery（Super+A + 三指手势）：常驻加载，随 service 存活
    GalleryMod.Gallery {}

    // Arrangements：smart gaps（单窗去边距/边框）+ rounded corners（全局窗体圆角）
    ArrangementsMod.Arrangements {}

    ConfigBinds {
        id: configBinds
    }

}
