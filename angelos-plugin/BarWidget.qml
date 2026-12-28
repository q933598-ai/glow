import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import qs.config
import qs.services
import qs.widgets
import qs.modules.bar

Item {
    id: root

    property var plugin
    property string screenName
    property var barWindow
    property int hpad: -1
    property bool barInk: false

    property string selectedProfile: plugin ? plugin.get("profile", "default") : "default"
    property string selectedMode: plugin ? plugin.get("mode", "system-proxy") : "system-proxy"
    property var profileNames: []
    property bool connected: false
    property bool statusKnown: false
    property string serviceState: ""
    property bool busy: false
    property bool importDialogOpen: false
    property string newProfileName: "default"
    property string vlessLink: ""
    property string pendingImportLink: ""
    property string pendingImportName: ""
    property string lastMessage: ""
    property var queuedPrivilegedCommand: []

    readonly property bool mac: Skin.mac
    readonly property bool barOpen: popup.visible
    readonly property string icon: "shield"
    readonly property string text: ""

    implicitWidth: mac ? macRow.implicitWidth + Skin.px(5) : pixelButton.implicitWidth
    implicitHeight: mac ? Skin.px(18) : pixelButton.implicitHeight

    function serviceName() {
        return "glow-user@" + selectedProfile + ".service";
    }

    function savePreference(key, value) {
        if (plugin)
            plugin.set(key, value);
    }

    function refreshProfiles() {
        if (!profilesProcess.running)
            profilesProcess.exec(["glow", "profiles"]);
    }

    function refreshStatus() {
        if (statusProcess.running || busy)
            return;
        const command = selectedMode === "tun"
            ? ["systemctl", "is-active", "glow.service"]
            : ["systemctl", "--user", "is-active", serviceName()];
        statusProcess.exec(command);
    }

    function chooseMode(value) {
        selectedMode = value;
        savePreference("mode", value);
        refreshStatus();
    }

    function chooseProfile(value) {
        selectedProfile = value;
        savePreference("profile", value);
        refreshStatus();
    }

    function openImportDialog() {
        // PopupWindow is an xdg_popup; it is not a reliable keyboard-input surface
        // for text fields on every Wayland compositor. Move editing to a layer overlay.
        popup.visible = false;
        importOpenDelay.restart();
    }

    function toggleConnection() {
        if (busy)
            return;

        if (selectedMode === "system-proxy" && !/^[A-Za-z0-9_-]{1,48}$/.test(selectedProfile)) {
            lastMessage = I18n.t("Некорректное имя профиля.", "Invalid profile name.");
            return;
        }

        busy = true;
        lastMessage = "";
        let command;
        if (selectedMode === "tun") {
            // A narrowly-scoped Polkit rule grants the active local wheel user
            // permission to start/stop only glow.service without a password.
            command = ["systemctl", connected ? "stop" : "start", "glow.service"];
        } else {
            command = ["systemctl", "--user", connected ? "stop" : "start", serviceName()];
        }
        if (selectedMode === "tun") {
            // The AngelOS Polkit prompt is an exclusive layer-shell overlay.
            // Close the bar popup first so it cannot retain keyboard focus in niri.
            queuedPrivilegedCommand = command;
            popup.visible = false;
            authDelay.start();
        } else {
            actionProcess.exec(command);
        }
    }

    function runQueuedPrivilegedCommand() {
        const command = queuedPrivilegedCommand;
        queuedPrivilegedCommand = [];
        if (command.length > 0)
            actionProcess.exec(command);
    }

    function saveProfile() {
        const link = vlessLink.trim();
        const profile = newProfileName.trim();

        if (selectedMode === "system-proxy" && !/^[A-Za-z0-9_-]{1,48}$/.test(profile)) {
            lastMessage = I18n.t("Имя: латинские буквы, цифры, дефис или подчёркивание.", "Use letters, numbers, - or _ for the profile name.");
            return;
        }
        if (!link) {
            lastMessage = I18n.t("Вставь VLESS-ссылку.", "Paste a VLESS share link.");
            return;
        }

        pendingImportName = selectedMode === "tun" ? "default" : profile;
        pendingImportLink = link;
        busy = true;
        lastMessage = "";

        if (selectedMode === "tun") {
            // The TUN unit runs as root and reads /etc/glow/profiles/default.vless.
            // Close the keyboard-focused editor before asking Polkit for permission.
            importDialogOpen = false;
            tunImportDelay.start();
        } else {
            importer.exec(["glow", "import", "--name", pendingImportName, "--stdin"]);
        }
    }

    PxButton {
        id: pixelButton
        visible: !root.mac
        anchors.fill: parent
        compact: true
        flat: true
        hpad: root.hpad
        barInk: root.barInk
        icon: "shield"
        checked: root.barOpen
        accent: root.connected
        onClicked: popup.toggle()
    }

    Row {
        id: macRow
        visible: root.mac
        anchors.centerIn: parent
        spacing: Skin.px(4)
        MacIcon {
            name: "shield"
            size: Skin.px(16)
            stroke: 2
            color: Skin.ink(root.screenName)
            anchors.verticalCenter: parent.verticalCenter
        }
        Rectangle {
            width: Skin.px(5)
            height: width
            radius: width / 2
            color: root.connected ? Skin.ok : Skin.textFaint
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    MouseArea {
        visible: root.mac
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: popup.toggle()
    }

    BarPopup {
        id: popup
        panelId: "glow"
        anchorItem: root
        above: BarLayout.bottom && !root.mac
        title: Skin.title("glow")
        icon: "shield"
        contentWidth: Skin.px(310)
        contentHeight: Skin.px(258)

        Column {
            anchors.fill: parent
            anchors.margins: Skin.px(12)
            spacing: Skin.px(8)

            Row {
                width: parent.width
                spacing: Skin.px(8)
                Rectangle {
                    width: Skin.px(8)
                    height: width
                    radius: width / 2
                    color: root.connected ? Skin.ok : root.busy ? Skin.warn : Skin.textFaint
                    anchors.verticalCenter: parent.verticalCenter
                }
                PxText {
                    text: root.busy
                        ? I18n.t("Выполняется действие…", "Working…")
                        : root.connected
                            ? I18n.t("Служба активна", "Service running")
                            : (root.selectedMode === "tun" && root.serviceState === "failed")
                                ? I18n.t("Ошибка запуска TUN", "TUN service failed")
                                : root.statusKnown
                                    ? I18n.t("Отключено", "Disconnected")
                                    : I18n.t("Проверка состояния…", "Checking status…")
                    kind: "title"
                    anchors.verticalCenter: parent.verticalCenter
                }
                Item { width: 1; height: 1 }
            }

            PxSegmented {
                width: parent.width
                model: [
                    { label: I18n.t("Прокси", "Proxy"), value: "system-proxy" },
                    { label: "TUN", value: "tun" }
                ]
                currentValue: root.selectedMode
                enabled: !root.busy && !root.connected
                onActivated: value => root.chooseMode(value)
            }

            PxText {
                width: parent.width
                visible: root.selectedMode === "tun"
                text: I18n.t(
                    "TUN использует системный профиль default. После однократной установки правила Glow сможет запускаться и останавливаться без пароля.",
                    "TUN uses the system profile 'default'. After installing the Glow Polkit rule once, it can start and stop without a password."
                )
                kind: "tiny"
                color: Skin.textDim
                wrapMode: Text.WordWrap
            }

            PxCombo {
                width: parent.width
                visible: root.selectedMode === "system-proxy"
                model: root.profileNames.map(name => ({ label: name, value: name }))
                currentValue: root.selectedProfile
                enabled: !root.busy && !root.connected
                placeholder: I18n.t("Нет сохранённых профилей", "No saved profiles")
                onActivated: value => root.chooseProfile(value)
            }

            PxButton {
                width: parent.width
                accent: !root.connected
                danger: root.connected
                enabled: !root.busy && (root.selectedMode === "tun" || root.profileNames.indexOf(root.selectedProfile) >= 0)
                text: root.busy
                    ? I18n.t("Подожди…", "Working…")
                    : root.connected
                        ? I18n.t("Отключить", "Disconnect")
                        : I18n.t("Подключить", "Connect")
                icon: root.connected ? "power-off" : "shield-check"
                onClicked: root.toggleConnection()
            }

            PxText {
                width: parent.width
                visible: root.connected || (root.selectedMode === "tun" && root.serviceState === "failed")
                text: root.connected
                    ? I18n.t(
                        "Служба systemd активна; постоянная проверка доступности VPN-сервера пока не включена.",
                        "The systemd service is active; continuous VPN server reachability checks are not implemented yet."
                    )
                    : I18n.t(
                        "Служба TUN завершилась с ошибкой. Логи: sudo journalctl -u glow.service -b -n 40 --no-pager",
                        "The TUN service failed. Logs: sudo journalctl -u glow.service -b -n 40 --no-pager"
                    )
                kind: "tiny"
                color: Skin.textDim
                wrapMode: Text.WordWrap
            }

            PxButton {
                width: parent.width
                flat: true
                compact: true
                icon: "plus"
                text: I18n.t("Добавить VLESS-профиль", "Add VLESS profile")
                onClicked: root.openImportDialog()
            }

            PxText {
                width: parent.width
                visible: root.lastMessage !== ""
                text: root.lastMessage
                color: root.lastMessage.indexOf("Saved profile") >= 0 || root.lastMessage.indexOf("сохранён") >= 0 ? Skin.ok : Skin.textDim
                kind: "tiny"
                wrapMode: Text.WordWrap
            }
        }
    }

    Process {
        id: profilesProcess
        stdout: StdioCollector { id: profilesOutput }
        stderr: StdioCollector { id: profilesError }
        onExited: exitCode => {
            const raw = profilesOutput.text.trim();
            if (exitCode === 0 && raw !== "" && raw !== "No profiles found.") {
                root.profileNames = raw.split(/\r?\n/).map(name => name.trim()).filter(name => name !== "");
                if (root.profileNames.indexOf(root.selectedProfile) < 0 && root.profileNames.length > 0)
                    root.chooseProfile(root.profileNames[0]);
            } else {
                root.profileNames = [];
                if (exitCode !== 0)
                    root.lastMessage = profilesError.text.trim() || I18n.t("Не удалось прочитать профили. Проверь установку Glow.", "Could not read profiles. Check the Glow installation.");
            }
        }
    }

    Process {
        id: tunImporter
        stdinEnabled: true
        stdout: StdioCollector { id: tunImportOutput }
        stderr: StdioCollector { id: tunImportError }
        onStarted: write(root.pendingImportLink + "\n")
        onExited: exitCode => {
            root.busy = false;
            root.pendingImportLink = "";
            root.pendingImportName = "";
            root.vlessLink = "";
            if (exitCode === 0) {
                root.lastMessage = I18n.t(
                    "Системный профиль TUN сохранён как default. Теперь нажми «Подключить».",
                    "System TUN profile saved as default. Press Connect now."
                );
                root.refreshStatus();
            } else {
                root.lastMessage = tunImportError.text.trim() || tunImportOutput.text.trim() || I18n.t(
                    "Не удалось сохранить системный профиль TUN.",
                    "Could not save the system TUN profile."
                );
            }
        }
    }

    Process {
        id: statusProcess
        stdout: StdioCollector { id: statusOutput }
        stderr: StdioCollector { id: statusError }
        onExited: exitCode => {
            const state = statusOutput.text.trim();
            root.serviceState = state;
            root.connected = exitCode === 0 && state === "active";
            root.statusKnown = true;
            if (state === "failed" && root.selectedMode === "tun")
                root.lastMessage = I18n.t(
                    "TUN-служба завершилась с ошибкой. Выполни: sudo journalctl -u glow.service -b -n 40 --no-pager",
                    "The TUN service failed. Run: sudo journalctl -u glow.service -b -n 40 --no-pager"
                );
            else if (exitCode !== 0 && statusError.text.trim().indexOf("could not be found") >= 0)
                root.lastMessage = I18n.t("Не найден user-unit. Инструкция есть в настройках Glow.", "User service unit not found. See Glow settings for setup.");
        }
    }

    Process {
        id: actionProcess
        stdout: StdioCollector { id: actionOutput }
        stderr: StdioCollector { id: actionError }
        onExited: exitCode => {
            root.busy = false;
            if (exitCode !== 0)
                root.lastMessage = actionError.text.trim() || actionOutput.text.trim() || I18n.t("Команда завершилась с ошибкой.", "The command failed.");
            else
                root.lastMessage = "";
            Qt.callLater(root.refreshStatus);
        }
    }

    Process {
        id: importer
        stdinEnabled: true
        stdout: StdioCollector { id: importOutput }
        stderr: StdioCollector { id: importError }
        onStarted: write(root.pendingImportLink + "\n")
        onExited: exitCode => {
            const importedName = root.pendingImportName;
            root.busy = false;
            root.pendingImportLink = "";
            root.pendingImportName = "";
            root.vlessLink = "";
            if (exitCode === 0) {
                root.lastMessage = I18n.t("Профиль сохранён.", "Profile saved.");
                root.newProfileName = importedName;
                root.chooseProfile(importedName);
                root.refreshProfiles();
            } else {
                root.lastMessage = importError.text.trim() || importOutput.text.trim() || I18n.t("Не удалось сохранить профиль.", "Could not save the profile.");
            }
        }
    }

    // Ask Polkit only after the text-entry overlay has disappeared.
    Timer {
        id: tunImportDelay
        interval: 250
        repeat: false
        onTriggered: tunImporter.exec([
            "pkexec", "/usr/bin/glow", "import",
            "--system", "--name", "default", "--stdin", "--force"
        ])
    }

    // Let the xdg_popup disappear before opening the keyboard-focused layer overlay.
    Timer {
        id: importOpenDelay
        interval: 100
        repeat: false
        onTriggered: root.importDialogOpen = true
    }

    // Dedicated layer-shell dialog: unlike BarPopup's xdg_popup, this window can
    // explicitly request exclusive keyboard focus for text entry in niri/wlroots.
    PanelWindow {
        id: importWindow
        screen: root.barWindow && root.barWindow.screen ? root.barWindow.screen : null
        visible: root.importDialogOpen
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        color: "#66000000"
        WlrLayershell.namespace: "glow-import"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        onVisibleChanged: {
            if (visible)
                Qt.callLater(() => {
                    if (root.selectedMode === "tun")
                        vlessLinkField.focusField();
                    else
                        profileNameField.focusField();
                });
        }

        // Match AngelOS's Polkit dialog pattern: do not put a full-screen
        // MouseArea over the dialog, or it can steal clicks from TextInput.
        PxWindow {
            id: importDialog
            z: 1
            anchors.centerIn: parent
            width: Skin.px(330)
            height: titleHeight + importColumn.implicitHeight + Skin.px(24)
            title: Skin.title("Glow")
            icon: "shield"
            onCloseClicked: root.importDialogOpen = false

            Column {
                id: importColumn
                width: parent.width
                spacing: Skin.px(7)

                PxText {
                    width: parent.width
                    text: I18n.t("Добавить VLESS-профиль", "Add a VLESS profile")
                    kind: "title"
                }
                PxText {
                    width: parent.width
                    visible: root.selectedMode === "tun"
                    text: I18n.t(
                        "Для TUN профиль будет сохранён как системный default в /etc/glow/profiles. Понадобится пароль администратора.",
                        "For TUN, the link will be saved as the system profile 'default' under /etc/glow/profiles. Administrator authorization is required."
                    )
                    color: Skin.textDim
                    kind: "tiny"
                    wrapMode: Text.WordWrap
                }
                PxField {
                    id: profileNameField
                    width: parent.width
                    visible: root.selectedMode === "system-proxy"
                    keepFocus: true
                    text: root.newProfileName
                    placeholder: I18n.t("Имя профиля", "Profile name")
                    onEdited: root.newProfileName = text
                }
                PxField {
                    id: vlessLinkField
                    width: parent.width
                    password: true
                    keepFocus: true
                    text: root.vlessLink
                    placeholder: I18n.t("VLESS-ссылка (скрытый ввод)", "VLESS link (hidden)")
                    onEdited: root.vlessLink = text
                }
                PxText {
                    width: parent.width
                    visible: root.lastMessage !== ""
                    text: root.lastMessage
                    color: root.lastMessage.indexOf("сохранён") >= 0 || root.lastMessage.indexOf("Saved profile") >= 0 ? Skin.ok : Skin.textDim
                    kind: "tiny"
                    wrapMode: Text.WordWrap
                }
                Row {
                    width: parent.width
                    spacing: Skin.px(6)
                    PxButton {
                        text: I18n.t("Отмена", "Cancel")
                        onClicked: root.importDialogOpen = false
                    }
                    PxButton {
                        width: parent.width - Skin.px(90)
                        accent: true
                        enabled: !root.busy
                        text: root.selectedMode === "tun"
                            ? I18n.t("Сохранить для TUN", "Save for TUN")
                            : I18n.t("Сохранить профиль", "Save profile")
                        icon: "save"
                        onClicked: root.saveProfile()
                    }
                }
            }
        }
    }

    // Let the layer-shell popup unmap before pkexec opens the Polkit overlay.
    Timer {
        id: authDelay
        interval: 250
        repeat: false
        onTriggered: root.runQueuedPrivilegedCommand()
    }

    Connections {
        target: Shell
        function onPolkitAskingChanged() {
            if (Shell.polkitAsking && popup.visible)
                popup.visible = false;
        }
    }

    Timer {
        interval: 5000
        repeat: true
        running: root.visible
        onTriggered: root.refreshStatus()
    }

    Component.onCompleted: {
        refreshProfiles();
        refreshStatus();
    }
}
