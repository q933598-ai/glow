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
    property string activePage: "servers"
    property var profileGroups: []
    property var collapsedGroups: []
    property string selectedGroupId: plugin ? plugin.get("selected_group", "main") : "main"
    property bool groupsInitialized: false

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

    function persistGroups() {
        savePreference("profile_groups_json", JSON.stringify(profileGroups));
    }

    function reconcileGroups() {
        let source = profileGroups;
        if (!groupsInitialized) {
            source = [];
            const stored = plugin ? plugin.get("profile_groups_json", "") : "";
            try {
                if (typeof stored === "string" && stored.length > 0)
                    source = JSON.parse(stored);
            } catch (error) {
                source = [];
            }
        }

        if (!Array.isArray(source))
            source = [];

        let normalized = [];
        let assigned = [];
        for (let i = 0; i < source.length; i++) {
            const item = source[i];
            if (!item || typeof item.id !== "string" || typeof item.name !== "string")
                continue;

            let names = [];
            if (Array.isArray(item.profiles)) {
                for (let j = 0; j < item.profiles.length; j++) {
                    const name = item.profiles[j];
                    if (typeof name === "string"
                            && root.profileNames.indexOf(name) >= 0
                            && assigned.indexOf(name) < 0) {
                        names.push(name);
                        assigned.push(name);
                    }
                }
            }
            normalized.push({ id: item.id, name: item.name, profiles: names });
        }

        if (normalized.length === 0) {
            normalized.push({
                id: "main",
                name: I18n.t("Группа 1", "Group 1"),
                profiles: []
            });
        }

        // Profiles imported before groups existed are assigned to the first group.
        for (let i = 0; i < root.profileNames.length; i++) {
            const name = root.profileNames[i];
            if (assigned.indexOf(name) < 0) {
                normalized[0].profiles.push(name);
                assigned.push(name);
            }
        }

        profileGroups = normalized;
        groupsInitialized = true;

        let selectedExists = false;
        for (let i = 0; i < profileGroups.length; i++) {
            if (profileGroups[i].id === selectedGroupId)
                selectedExists = true;
        }
        if (!selectedExists) {
            selectedGroupId = profileGroups[0].id;
            savePreference("selected_group", selectedGroupId);
        }

        persistGroups();
    }

    function profilesForGroup(groupId) {
        for (let i = 0; i < profileGroups.length; i++) {
            if (profileGroups[i].id === groupId)
                return profileGroups[i].profiles;
        }
        return [];
    }

    function isGroupCollapsed(groupId) {
        return collapsedGroups.indexOf(groupId) >= 0;
    }

    function toggleGroup(groupId) {
        let next = collapsedGroups.slice();
        const index = next.indexOf(groupId);
        if (index >= 0)
            next.splice(index, 1);
        else
            next.push(groupId);
        collapsedGroups = next;
    }

    function chooseGroup(groupId) {
        selectedGroupId = groupId;
        savePreference("selected_group", groupId);
    }

    function createGroup() {
        const id = "group-" + Date.now();
        const next = profileGroups.slice();
        next.push({
            id: id,
            name: I18n.t("Группа ", "Group ") + (next.length + 1),
            profiles: []
        });
        profileGroups = next;
        chooseGroup(id);
        persistGroups();
    }

    function removeGroup(groupId) {
        if (profileGroups.length <= 1)
            return;

        let next = profileGroups.slice();
        const index = next.findIndex(group => group.id === groupId);
        if (index < 0)
            return;

        const removed = next[index];
        const targetIndex = index === 0 ? 1 : 0;
        const target = Object.assign({}, next[targetIndex]);
        target.profiles = target.profiles.concat(removed.profiles);
        next[targetIndex] = target;
        next.splice(index, 1);
        profileGroups = next;

        if (selectedGroupId === groupId)
            chooseGroup(target.id);
        persistGroups();
    }

    function assignProfileToSelectedGroup(profileName) {
        let next = profileGroups.map(group => ({
            id: group.id,
            name: group.name,
            profiles: group.profiles.filter(name => name !== profileName)
        }));
        const target = next.find(group => group.id === selectedGroupId) || next[0];
        if (target && target.profiles.indexOf(profileName) < 0)
            target.profiles.push(profileName);
        profileGroups = next;
        persistGroups();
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
        contentWidth: Skin.px(650)
        contentHeight: Skin.px(370)

        Row {
            anchors.fill: parent
            anchors.margins: Skin.px(10)
            spacing: Skin.px(9)

            // Pixel navigation rail. PxButton and PxIcon inherit the active AngelOS look.
            SkinCard {
                id: navRail
                width: Skin.px(46)
                height: parent.height
                padding: 0
                pixelColor: Theme.panelAlt

                Column {
                    anchors.fill: parent
                    anchors.topMargin: Skin.px(8)
                    spacing: Skin.px(8)

                    Rectangle {
                        width: Skin.px(34)
                        height: Skin.px(34)
                        anchors.horizontalCenter: parent.horizontalCenter
                        radius: Skin.radius
                        color: Qt.alpha(Skin.accent, 0.16)
                        border.width: 1
                        border.color: Skin.accent

                        PxIcon {
                            anchors.centerIn: parent
                            name: "shield"
                            pixel: Math.max(1, Theme.u - 1)
                            ink: Skin.text
                            fill: Skin.accent
                            fill2: Theme.accent2
                            light: Theme.accent3
                        }
                    }

                    PxButton {
                        width: Skin.px(34)
                        height: Skin.px(34)
                        anchors.horizontalCenter: parent.horizontalCenter
                        flat: true
                        compact: true
                        icon: "network"
                        checked: root.activePage === "servers"
                        accent: root.activePage === "servers"
                        onClicked: root.activePage = "servers"
                    }

                    PxButton {
                        width: Skin.px(34)
                        height: Skin.px(34)
                        anchors.horizontalCenter: parent.horizontalCenter
                        flat: true
                        compact: true
                        icon: "settings"
                        checked: root.activePage === "settings"
                        accent: root.activePage === "settings"
                        onClicked: root.activePage = "settings"
                    }

                    PxButton {
                        width: Skin.px(34)
                        height: Skin.px(34)
                        anchors.horizontalCenter: parent.horizontalCenter
                        flat: true
                        compact: true
                        icon: "info"
                        checked: root.activePage === "about"
                        accent: root.activePage === "about"
                        onClicked: root.activePage = "about"
                    }
                }
            }

            // Server list page: real saved profiles are grouped locally in the plugin.
            SkinCard {
                id: serverPanel
                visible: root.activePage === "servers"
                width: Skin.px(260)
                height: parent.height
                padding: Skin.px(9)
                pixelColor: Theme.panelAlt

                Column {
                    anchors.fill: parent
                    spacing: Skin.px(7)

                    Row {
                        width: parent.width
                        height: Skin.px(30)
                        spacing: Skin.px(5)
                        PxText {
                            id: serversTitle
                            kind: "title"
                            text: I18n.t("СЕРВЕРЫ", "SERVERS")
                            color: Skin.ink(root.screenName)
                            font.pixelSize: Skin.px(15)
                            font.bold: true
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Item {
                            width: Math.max(0, parent.width - serversTitle.implicitWidth - importProfileButton.width - Skin.px(5))
                            height: 1
                        }
                        PxButton {
                            id: importProfileButton
                            compact: true
                            flat: true
                            icon: "plus"
                            enabled: !root.busy
                            onClicked: root.openImportDialog()
                        }
                    }

                    Rectangle {
                        visible: root.selectedMode === "tun"
                        width: parent.width
                        height: Skin.px(44)
                        radius: Skin.radius
                        color: Theme.panel
                        border.width: 1
                        border.color: Skin.accent
                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: Skin.px(10)
                            anchors.rightMargin: Skin.px(8)
                            spacing: Skin.px(8)
                            PxIcon {
                                name: "server"
                                pixel: Math.max(1, Theme.u - 1)
                                ink: Skin.text
                                fill: Skin.accent
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: Skin.px(1)
                                PxText {
                                    text: "default"
                                    color: Skin.ink(root.screenName)
                                    font.pixelSize: Skin.px(13)
                                    font.bold: true
                                }
                                PxText {
                                    text: I18n.t("Системный профиль TUN", "System TUN profile")
                                    color: Skin.textDim
                                    font.pixelSize: Skin.px(10)
                                }
                            }
                            PxText {
                                text: "●"
                                color: root.connected ? Skin.ok : Skin.textFaint
                                font.pixelSize: Skin.px(12)
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }

                    Flickable {
                        id: groupScroller
                        visible: root.selectedMode === "system-proxy"
                        width: parent.width
                        height: parent.height - Skin.px(105)
                        clip: true
                        contentWidth: width
                        contentHeight: groupsColumn.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: groupsColumn
                            width: groupScroller.width
                            spacing: Skin.px(4)

                            Repeater {
                                model: root.profileGroups

                                delegate: Column {
                                    id: groupDelegate
                                    property var groupData: modelData
                                    width: groupsColumn.width
                                    spacing: Skin.px(3)

                                    Row {
                                        width: parent.width
                                        height: Skin.px(31)
                                        spacing: Skin.px(4)

                                        PxButton {
                                            width: Skin.px(28)
                                            compact: true
                                            flat: true
                                            icon: root.isGroupCollapsed(groupDelegate.groupData.id) ? "chevron-right" : "chevron-down"
                                            onClicked: root.toggleGroup(groupDelegate.groupData.id)
                                        }

                                        Item {
                                            width: parent.width - Skin.px(88)
                                            height: parent.height

                                            PxText {
                                                anchors.fill: parent
                                                text: groupDelegate.groupData.name
                                                color: root.selectedGroupId === groupDelegate.groupData.id ? "#c9beff" : Skin.ink(root.screenName)
                                                font.pixelSize: Skin.px(13)
                                                font.bold: true
                                                verticalAlignment: Text.AlignVCenter
                                                elide: Text.ElideRight
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.chooseGroup(groupDelegate.groupData.id)
                                            }
                                        }

                                        PxText {
                                            text: String(groupDelegate.groupData.profiles.length)
                                            color: Skin.textDim
                                            font.pixelSize: Skin.px(10)
                                            verticalAlignment: Text.AlignVCenter
                                        }

                                        PxButton {
                                            compact: true
                                            flat: true
                                            icon: "x"
                                            visible: root.profileGroups.length > 1
                                            onClicked: root.removeGroup(groupDelegate.groupData.id)
                                        }
                                    }

                                    Column {
                                        width: parent.width
                                        visible: !root.isGroupCollapsed(groupDelegate.groupData.id)
                                        spacing: Skin.px(3)

                                        Repeater {
                                            model: root.profilesForGroup(groupDelegate.groupData.id)

                                            delegate: Rectangle {
                                                property string profileName: modelData
                                                width: parent.width - Skin.px(12)
                                                height: Skin.px(38)
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                radius: Skin.radius
                                                color: root.selectedProfile === profileName ? Qt.alpha(Skin.accent, 0.16) : Theme.panel
                                                border.width: root.selectedProfile === profileName ? 1 : 0
                                                border.color: Skin.accent

                                                Row {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: Skin.px(9)
                                                    anchors.rightMargin: Skin.px(8)
                                                    spacing: Skin.px(8)

                                                    PxIcon {
                                                        name: "server"
                                                        pixel: Math.max(1, Theme.u - 1)
                                                        ink: Skin.text
                                                        fill: Skin.accent
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }
                                                    PxText {
                                                        text: profileName
                                                        color: Skin.ink(root.screenName)
                                                        font.pixelSize: Skin.px(12)
                                                        verticalAlignment: Text.AlignVCenter
                                                        elide: Text.ElideRight
                                                        width: parent.width - Skin.px(44)
                                                    }
                                                }

                                                MouseArea {
                                                    anchors.fill: parent
                                                    enabled: !root.busy && !root.connected
                                                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                    onClicked: root.chooseProfile(profileName)
                                                }
                                            }
                                        }

                                        PxText {
                                            visible: groupDelegate.groupData.profiles.length === 0
                                            text: I18n.t("В этой группе пока пусто", "No servers in this group yet")
                                            color: Skin.textFaint
                                            font.pixelSize: Skin.px(10)
                                            leftPadding: Skin.px(34)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    PxButton {
                        visible: root.selectedMode === "system-proxy"
                        width: parent.width
                        flat: true
                        compact: true
                        icon: "plus"
                        text: I18n.t("Новая группа", "New group")
                        onClicked: root.createGroup()
                    }

                    PxText {
                        visible: root.selectedMode === "system-proxy" && root.profileNames.length === 0
                        width: parent.width
                        text: I18n.t("Добавь VLESS-ссылку кнопкой «+» выше.", "Import a VLESS link with the + button above.")
                        color: Skin.textDim
                        font.pixelSize: Skin.px(10)
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // Connection card, or the selected secondary page.
            SkinCard {
                id: connectionPanel
                visible: root.activePage === "servers"
                width: parent.width - navRail.width - serverPanel.width - Skin.px(18)
                height: parent.height
                padding: Skin.px(12)
                pixelColor: Theme.panelAlt

                Column {
                    anchors.fill: parent
                    spacing: Skin.px(6)

                    Row {
                        width: parent.width
                        height: Skin.px(28)
                        PxText {
                            id: connectionHeading
                            kind: "tiny"
                            text: I18n.t("ПОДКЛЮЧЕНИЕ", "CONNECTION")
                            color: Skin.textDim
                            font.pixelSize: Skin.px(11)
                            font.bold: true
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Item {
                            width: Math.max(0, parent.width - connectionHeading.implicitWidth - statusPill.width - Skin.px(5))
                            height: 1
                        }
                        Rectangle {
                            id: statusPill
                            width: statusLabel.implicitWidth + Skin.px(18)
                            height: Skin.px(24)
                            radius: Skin.cardRadius
                            color: root.connected ? Qt.alpha(Skin.ok, 0.16) : root.busy ? Qt.alpha(Skin.warn, 0.16) : Theme.panelAlt
                            Row {
                                anchors.centerIn: parent
                                spacing: Skin.px(5)
                                Rectangle {
                                    width: Skin.px(7)
                                    height: width
                                    radius: Skin.radius
                                    color: root.connected ? Skin.ok : root.busy ? Skin.warn : Skin.textFaint
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                PxText {
                                    id: statusLabel
                                    kind: "tiny"
                                    text: root.busy
                                        ? I18n.t("Выполняется", "Working")
                                        : root.connected
                                            ? I18n.t("Служба активна", "Service active")
                                            : (root.selectedMode === "tun" && root.serviceState === "failed")
                                                ? I18n.t("Ошибка TUN", "TUN error")
                                                : root.statusKnown
                                                    ? I18n.t("Отключено", "Disconnected")
                                                    : I18n.t("Проверка…", "Checking…")
                                    color: root.connected ? Skin.ok : root.busy ? Skin.warn : Skin.ink(root.screenName)
                                    font.pixelSize: Skin.px(10)
                                    font.bold: true
                                }
                            }
                        }
                    }

                    Item { width: 1; height: Skin.px(5) }

                    SkinCard {
                        id: powerButton
                        width: Skin.px(112)
                        height: Skin.px(104)
                        anchors.horizontalCenter: parent.horizontalCenter
                        padding: 0
                        pixelColor: Qt.alpha(root.connected ? Skin.ok : Skin.accent, 0.14)

                        PxIcon {
                            anchors.centerIn: parent
                            name: "shield"
                            pixel: Theme.u * 2
                            ink: Skin.text
                            fill: root.connected ? Skin.ok : Skin.accent
                            fill2: Theme.accent2
                            light: Theme.accent3
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: !root.busy && (root.selectedMode === "tun" || root.profileNames.indexOf(root.selectedProfile) >= 0)
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.toggleConnection()
                        }
                    }

                    PxText {
                        width: parent.width
                        kind: "title"
                        text: root.busy
                            ? I18n.t("Подключаемся…", "Working…")
                            : root.connected
                                ? I18n.t("Служба активна", "Service active")
                                : I18n.t("Отключено", "Disconnected")
                        color: Skin.ink(root.screenName)
                        font.pixelSize: Skin.px(21)
                        font.bold: true
                        horizontalAlignment: Text.AlignHCenter
                    }

                    PxText {
                        width: parent.width
                        text: root.selectedMode === "tun"
                            ? I18n.t("Системный профиль · default", "System profile · default")
                            : root.selectedProfile + " · System Proxy"
                        color: Skin.textDim
                        font.pixelSize: Skin.px(11)
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideMiddle
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Skin.separator
                    }

                    Row {
                        width: parent.width
                        height: Skin.px(28)
                        PxText {
                            id: modeCaption
                            text: I18n.t("Режим", "Mode")
                            color: Skin.textDim
                            font.pixelSize: Skin.px(11)
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Item {
                            width: Math.max(0, parent.width - modeCaption.implicitWidth - modeValue.implicitWidth)
                            height: 1
                        }
                        PxText {
                            id: modeValue
                            text: root.selectedMode === "tun" ? "TUN" : "System Proxy"
                            color: Skin.ink(root.screenName)
                            font.pixelSize: Skin.px(11)
                            font.bold: true
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    PxText {
                        visible: root.connected
                        width: parent.width
                        text: I18n.t(
                            "Состояние systemd активно; проверка доступности VPN-сервера в реальном времени пока не реализована.",
                            "The systemd service is active; continuous VPN reachability checks are not implemented yet."
                        )
                        color: Skin.textDim
                        font.pixelSize: Skin.px(9)
                        wrapMode: Text.WordWrap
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

            SkinCard {
                visible: root.activePage === "settings"
                width: parent.width - navRail.width - Skin.px(9)
                height: parent.height
                padding: Skin.px(14)
                pixelColor: Theme.panelAlt

                Column {
                    anchors.fill: parent
                    spacing: Skin.px(12)

                    PxText {
                        kind: "title"
                        text: I18n.t("Настройки", "Settings")
                        color: Skin.ink(root.screenName)
                        font.pixelSize: Skin.px(20)
                        font.bold: true
                    }

                    PxText {
                        text: I18n.t("Режим подключения", "Connection mode")
                        color: Skin.ink(root.screenName)
                        font.pixelSize: Skin.px(13)
                        font.bold: true
                    }

                    PxSegmented {
                        width: parent.width
                        model: [
                            { label: I18n.t("System Proxy", "System Proxy"), value: "system-proxy" },
                            { label: "TUN", value: "tun" }
                        ]
                        currentValue: root.selectedMode
                        enabled: !root.busy && !root.connected
                        onActivated: value => root.chooseMode(value)
                    }

                    Rectangle {
                        width: parent.width
                        radius: Skin.radius
                        color: Theme.panel
                        border.width: 1
                        border.color: Theme.edge
                        height: modeDescription.implicitHeight + Skin.px(22)
                        PxText {
                            id: modeDescription
                            anchors.fill: parent
                            anchors.margins: Skin.px(11)
                            text: root.selectedMode === "tun"
                                ? I18n.t(
                                    "TUN направляет системный трафик через виртуальный сетевой интерфейс. Подходит для приложений, которые игнорируют системный прокси. Для работы нужен системный профиль default и разрешение Polkit.",
                                    "TUN routes system traffic through a virtual network interface. It also covers applications that ignore the system proxy. It requires the system profile 'default' and Polkit authorization."
                                )
                                : I18n.t(
                                    "System Proxy включает локальный HTTP/SOCKS-прокси и системные настройки прокси рабочего стола. Некоторые приложения могут игнорировать системный прокси.",
                                    "System Proxy starts a local HTTP/SOCKS proxy and updates the desktop proxy settings. Some applications may ignore the system proxy."
                                )
                            color: Skin.textDim
                            font.pixelSize: Skin.px(12)
                            wrapMode: Text.WordWrap
                        }
                    }

                    PxText {
                        text: I18n.t("Профиль", "Profile")
                        color: Skin.ink(root.screenName)
                        font.pixelSize: Skin.px(13)
                        font.bold: true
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

                    PxText {
                        width: parent.width
                        visible: root.selectedMode === "tun"
                        text: I18n.t("Для TUN используется отдельный системный профиль default.", "TUN uses a separate system profile named default.")
                        color: Skin.textDim
                        kind: "tiny"
                    }

                    Item { width: 1; height: 1 }
                    PxButton {
                        flat: true
                        compact: true
                        icon: "plus"
                        text: I18n.t("Добавить VLESS-профиль", "Add VLESS profile")
                        onClicked: root.openImportDialog()
                    }
                }
            }

            SkinCard {
                visible: root.activePage === "about"
                width: parent.width - navRail.width - Skin.px(9)
                height: parent.height
                padding: Skin.px(14)
                pixelColor: Theme.panelAlt

                Column {
                    anchors.fill: parent
                    spacing: Skin.px(10)

                    PxText {
                        kind: "big"
                        text: "Glow"
                        color: Skin.ink(root.screenName)
                        font.pixelSize: Skin.px(24)
                        font.bold: true
                    }
                    PxText {
                        kind: "body"
                        text: I18n.t("VPN для AngelOS", "VPN for AngelOS")
                        color: Skin.textDim
                        font.pixelSize: Skin.px(13)
                    }
                    Rectangle { width: parent.width; height: 1; color: Skin.separator }
                    PxText {
                        text: I18n.t(
                            "Нативный плагин Quickshell. Rust управляет профилями и sing-box, а этот popup отвечает за интерфейс.",
                            "A native Quickshell plugin. Rust manages profiles and sing-box; this popup provides the interface."
                        )
                        color: Skin.textDim
                        font.pixelSize: Skin.px(12)
                        wrapMode: Text.WordWrap
                    }
                    PxText {
                        kind: "tiny"
                        text: "AngelOS · Quickshell · sing-box"
                        color: Skin.textFaint
                        font.pixelSize: Skin.px(10)
                    }
                }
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
                root.reconcileGroups();
                if (root.profileNames.indexOf(root.selectedProfile) < 0 && root.profileNames.length > 0)
                    root.chooseProfile(root.profileNames[0]);
            } else {
                root.profileNames = [];
                if (exitCode === 0)
                    root.reconcileGroups();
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
                root.assignProfileToSelectedGroup(importedName);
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
