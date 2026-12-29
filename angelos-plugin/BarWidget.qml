import QtQuick
import "."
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

    property string selectedMode: plugin ? plugin.get("mode", "system-proxy") : "system-proxy"
    property string selectedProfile: plugin
        ? plugin.get(selectedMode === "tun" ? "tun_profile" : "profile", "default")
        : "default"
    property var profileNames: []
    property bool profileRefreshPending: false
    property string profilesRequestedMode: ""
    property var pingResults: ({})
    property bool connected: false
    property bool statusKnown: false
    property bool statusInitialized: false
    property int connectedSeconds: 0
    property bool autostartEnabled: false
    property bool pendingAutostart: false
    property string pingResultsText: ""
    property bool pingBusy: false
    property string editingGroupId: ""
    property string editingGroupName: ""
    property bool auraEnabled: readBooleanPreference("connection_aura", true)
    property bool phonkEnabled: readBooleanPreference("connection_phonk", true)
    property bool auraActive: false
    property string serviceState: ""
    property bool busy: false
    property bool importDialogOpen: false
    property bool deleteConfirmOpen: false
    property string newProfileName: "default"
    property string vlessLink: ""
    property string pendingImportLink: ""
    property string pendingImportName: ""
    property string pendingImportGroupId: "main"
    property string newImportGroupName: ""
    property string lastMessage: ""
    property var queuedPrivilegedCommand: []
    property var pendingPingCommand: []
    property bool pendingPingReopen: false
    property string previousSelectedProfile: ""
    property bool switchingProfile: false
    property string pendingDeleteProfile: ""
    property bool pendingDeleteReopen: false
    property string activePage: "servers"
    property var profileGroups: []
    property var collapsedGroups: []
    property string selectedGroupId: plugin
        ? plugin.get(selectedMode === "tun" ? "selected_group_tun" : "selected_group", "main")
        : "main"
    property bool groupsInitialized: false

    readonly property bool mac: Skin.mac
    readonly property bool barOpen: popup.visible
    readonly property string icon: "shield"
    readonly property string text: ""

    implicitWidth: mac ? macRow.implicitWidth + Skin.px(5) : Skin.px(34)
    implicitHeight: mac ? Skin.px(18) : Skin.px(34)

    function serviceName() {
        return "glow-user@" + selectedProfile + ".service";
    }

    function savePreference(key, value) {
        if (plugin)
            plugin.set(key, value);
    }

    function readBooleanPreference(key, fallback) {
        const defaultValue = fallback ? "true" : "false";
        const value = plugin ? plugin.get(key, defaultValue) : defaultValue;
        return value === true || value === 1 || value === "true" || value === "1";
    }

    function setAuraEnabled(value) {
        auraEnabled = value;
        savePreference("connection_aura", value ? "true" : "false");
        if (!value)
            auraActive = false;
    }

    function setPhonkEnabled(value) {
        phonkEnabled = value;
        savePreference("connection_phonk", value ? "true" : "false");
    }

    function showConnectionEffect() {
        if (auraEnabled) {
            auraActive = true;
            auraTimer.restart();
        }

        if (phonkEnabled && !soundProcess.running) {
            const soundUrl = String(Qt.resolvedUrl("assets/connect-phonk.wav"));
            const soundPath = decodeURIComponent(soundUrl.indexOf("file://") === 0 ? soundUrl.substring(7) : soundUrl);
            soundProcess.exec([
                "sh", "-c",
                "if command -v pw-play >/dev/null 2>&1; then exec pw-play \"$1\"; elif command -v paplay >/dev/null 2>&1; then exec paplay \"$1\"; else exit 127; fi",
                "glow", soundPath
            ]);
        }
    }

    function groupStorageKey() {
        return selectedMode === "tun" ? "profile_groups_tun_json" : "profile_groups_json";
    }

    function refreshProfiles() {
        if (profilesProcess.running) {
            profileRefreshPending = true;
            return;
        }
        profileRefreshPending = false;
        profilesRequestedMode = selectedMode;
        const command = ["glow", "profiles"];
        if (selectedMode === "tun")
            command.push("--system");
        profilesProcess.exec(command);
    }

    function refreshStatus() {
        if (statusProcess.running || busy)
            return;
        const command = selectedMode === "tun"
            ? ["systemctl", "is-active", "glow.service"]
            : ["systemctl", "--user", "is-active", serviceName()];
        statusProcess.exec(command);
    }

    function refreshAutostart() {
        if (autostartStatusProcess.running)
            return;
        const command = selectedMode === "tun"
            ? ["systemctl", "is-enabled", "glow.service"]
            : ["systemctl", "--user", "is-enabled", serviceName()];
        autostartStatusProcess.exec(command);
    }

    function refreshConnectionTime() {
        if (!connected || connectionTimeProcess.running)
            return;
        connectionTimeProcess.exec([
            "sh", "-c",
            'if [ "$1" = "tun" ]; then systemctl show -p ActiveEnterTimestampMonotonic --value glow.service; else systemctl --user show -p ActiveEnterTimestampMonotonic --value "$2"; fi; cat /proc/uptime',
            "glow", selectedMode, serviceName()
        ]);
    }

    function formattedConnectionTime() {
        const hours = Math.floor(connectedSeconds / 3600);
        const minutes = Math.floor((connectedSeconds % 3600) / 60);
        const seconds = connectedSeconds % 60;
        return [hours, minutes, seconds].map(value => String(value).padStart(2, "0")).join(":");
    }

    function setAutostart(value) {
        if (busy)
            return;
        pendingAutostart = value;
        busy = true;
        lastMessage = "";
        const command = selectedMode === "tun"
            ? ["pkexec", "/usr/bin/glow", "autostart", "--profile", selectedProfile, value ? "--enable" : "--disable"]
            : ["systemctl", "--user", value ? "enable" : "disable", serviceName()];
        if (selectedMode === "tun") {
            popup.visible = false;
            autostartDelay.start();
        } else {
            autostartProcess.exec(command);
        }
    }

    function runPing(allProfiles) {
        if (pingBusy)
            return;
        if (!allProfiles && !selectedProfile) {
            lastMessage = I18n.t("Сначала выбери VPN.", "Select a VPN first.");
            return;
        }
        pingBusy = true;
        pingResults = ({});
        pingResultsText = "";
        lastMessage = "";
        const command = ["glow", "ping"];
        if (allProfiles)
            command.push("--all");
        else
            command.push("--profile", selectedProfile);
        if (selectedMode === "tun") {
            command.push("--system");
            pendingPingCommand = ["/usr/bin/pkexec", "/usr/bin/glow"].concat(command.slice(1));
            pendingPingReopen = true;
            popup.visible = false;
            pingDelay.start();
        } else {
            pingProcess.exec(command);
        }
    }

    function chooseMode(value) {
        selectedMode = value;
        savePreference("mode", value);
        selectedProfile = plugin
            ? plugin.get(value === "tun" ? "tun_profile" : "profile", "default")
            : "default";
        selectedGroupId = plugin
            ? plugin.get(value === "tun" ? "selected_group_tun" : "selected_group", "main")
            : "main";
        profileGroups = [];
        groupsInitialized = false;
        editingGroupId = "";
        refreshProfiles();
        refreshStatus();
        refreshAutostart();
    }

    function chooseProfile(value) {
        if (!value || value === selectedProfile || busy || pingBusy)
            return;

        const previous = selectedProfile;
        if (connected) {
            previousSelectedProfile = previous;
            selectedProfile = value;
            savePreference(selectedMode === "tun" ? "tun_profile" : "profile", value);
            busy = true;
            lastMessage = "";

            if (selectedMode === "tun") {
                switchingProfile = true;
                popup.visible = false;
                systemProfileDelay.start();
            } else {
                profileSwitchProcess.exec([
                    "sh", "-c",
                    'systemctl --user stop "$1" && { systemctl --user start "$2" || { systemctl --user start "$1" >/dev/null 2>&1 || true; exit 1; }; }',
                    "glow",
                    "glow-user@" + previous + ".service",
                    "glow-user@" + value + ".service"
                ]);
            }
            return;
        }

        selectedProfile = value;
        savePreference(selectedMode === "tun" ? "tun_profile" : "profile", value);

        // Keep the system boot profile in sync when TUN autostart is enabled.
        if (selectedMode === "tun" && autostartEnabled) {
            pendingAutostart = true;
            busy = true;
            popup.visible = false;
            autostartDelay.start();
        }

        refreshStatus();
        refreshAutostart();
    }

    function persistGroups() {
        savePreference(groupStorageKey(), JSON.stringify(profileGroups));
    }

    function reconcileGroups() {
        let source = profileGroups;
        if (!groupsInitialized) {
            source = [];
            const stored = plugin ? plugin.get(groupStorageKey(), "") : "";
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
            savePreference(selectedMode === "tun" ? "selected_group_tun" : "selected_group", selectedGroupId);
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
        savePreference(selectedMode === "tun" ? "selected_group_tun" : "selected_group", groupId);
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

    function assignProfileToGroup(profileName, groupId) {
        let next = profileGroups.map(group => ({
            id: group.id,
            name: group.name,
            profiles: group.profiles.filter(name => name !== profileName)
        }));
        const target = next.find(group => group.id === groupId) || next[0];
        if (target && target.profiles.indexOf(profileName) < 0)
            target.profiles.push(profileName);
        profileGroups = next;
        persistGroups();
    }

    function askRemoveProfile(profileName) {
        if (busy || pingBusy)
            return;
        if (profileName === selectedProfile && (connected || autostartEnabled)) {
            lastMessage = I18n.t(
                "Сначала отключи VPN и выключи его автозапуск, затем можно удалить этот профиль.",
                "Disconnect this VPN and disable its autostart before removing this profile."
            );
            return;
        }

        pendingDeleteProfile = profileName;
        deleteConfirmOpen = true;
    }

    function cancelRemoveProfile() {
        deleteConfirmOpen = false;
        pendingDeleteProfile = "";
    }

    function confirmRemoveProfile() {
        if (!pendingDeleteProfile || busy)
            return;

        deleteConfirmOpen = false;
        pendingDeleteReopen = selectedMode === "tun";
        busy = true;
        lastMessage = "";
        if (selectedMode === "tun") {
            popup.visible = false;
            deleteProfileDelay.start();
        } else {
            deleteProfileProcess.exec(["glow", "remove-profile", "--name", pendingDeleteProfile]);
        }
    }

    function finishProfileRemoval(exitCode, output, error) {
        const removedName = pendingDeleteProfile;
        pendingDeleteProfile = "";
        busy = false;

        if (exitCode !== 0) {
            lastMessage = error.trim() || output.trim() || I18n.t(
                "Не удалось удалить VPN-профиль.",
                "Could not remove the VPN profile."
            );
        } else {
            profileGroups = profileGroups.map(group => ({
                id: group.id,
                name: group.name,
                profiles: group.profiles.filter(name => name !== removedName)
            }));
            persistGroups();

            if (selectedProfile === removedName) {
                const remaining = profileNames.filter(name => name !== removedName);
                selectedProfile = remaining.length > 0 ? remaining[0] : "";
                savePreference(selectedMode === "tun" ? "tun_profile" : "profile", selectedProfile);
            }
            lastMessage = I18n.t("VPN-профиль удалён.", "VPN profile removed.");
            refreshProfiles();
        }

        if (pendingDeleteReopen) {
            pendingDeleteReopen = false;
            Qt.callLater(() => popup.visible = true);
        }
    }

    function assignImportedProfileToGroup(profileName) {
        if (pendingImportGroupId === "__new__") {
            const id = "group-" + Date.now();
            const name = newImportGroupName.trim().slice(0, 40);
            const next = profileGroups.slice();
            next.push({
                id: id,
                name: name,
                profiles: [profileName]
            });
            profileGroups = next;
            chooseGroup(id);
            pendingImportGroupId = id;
            newImportGroupName = I18n.t("Группа " + (next.length + 1), "Group " + (next.length + 1));
            persistGroups();
            return;
        }

        const target = profileGroups.some(group => group.id === pendingImportGroupId)
            ? pendingImportGroupId
            : selectedGroupId;
        assignProfileToGroup(profileName, target);
        chooseGroup(target);
    }

    function beginRenameGroup(group) {
        editingGroupId = group.id;
        editingGroupName = group.name;
    }

    function commitGroupRename() {
        const nextName = editingGroupName.trim();
        if (nextName.length === 0) {
            editingGroupId = "";
            return;
        }
        profileGroups = profileGroups.map(group => group.id === editingGroupId
            ? { id: group.id, name: nextName.slice(0, 40), profiles: group.profiles }
            : group);
        editingGroupId = "";
        persistGroups();
    }

    function cancelGroupRename() {
        editingGroupId = "";
        editingGroupName = "";
    }

    function openImportDialog() {
        if (busy)
            return;
        if (!newProfileName || profileNames.indexOf(newProfileName) >= 0) {
            let suffix = 1;
            let candidate = "vpn-" + suffix;
            while (profileNames.indexOf(candidate) >= 0) {
                suffix += 1;
                candidate = "vpn-" + suffix;
            }
            newProfileName = candidate;
        }
        pendingImportGroupId = selectedGroupId;
        newImportGroupName = I18n.t("Группа " + (profileGroups.length + 1), "Group " + (profileGroups.length + 1));
        lastMessage = "";
        // PopupWindow is an xdg_popup; it is not a reliable keyboard-input surface
        // for text fields on every Wayland compositor. Move editing to a layer overlay.
        popup.visible = false;
        importOpenDelay.restart();
    }

    function toggleConnection() {
        if (busy)
            return;

        if (!/^[A-Za-z0-9_-]{1,48}$/.test(selectedProfile)) {
            lastMessage = I18n.t("Некорректное имя профиля.", "Invalid profile name.");
            return;
        }

        busy = true;
        lastMessage = "";
        if (selectedMode === "tun" && !connected) {
            popup.visible = false;
            systemProfileDelay.start();
            return;
        }

        const command = selectedMode === "tun"
            ? ["systemctl", "stop", "glow.service"]
            : ["systemctl", "--user", connected ? "stop" : "start", serviceName()];
        if (selectedMode === "tun") {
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

    function restartCore() {
        if (busy || !connected)
            return;

        busy = true;
        lastMessage = "";
        const command = selectedMode === "tun"
            ? ["systemctl", "restart", "glow.service"]
            : ["systemctl", "--user", "restart", serviceName()];

        if (selectedMode === "tun") {
            queuedPrivilegedCommand = command;
            popup.visible = false;
            authDelay.start();
        } else {
            actionProcess.exec(command);
        }
    }

    function restartAngelOS() {
        if (busy)
            return;
        popup.visible = false;
        shellRestartDelay.start();
    }

    function saveProfile() {
        const link = vlessLink.trim();
        const profile = newProfileName.trim();

        if (!/^[A-Za-z0-9_-]{1,48}$/.test(profile)) {
            lastMessage = I18n.t("Имя: латинские буквы, цифры, дефис или подчёркивание.", "Use letters, numbers, - or _ for the profile name.");
            return;
        }
        if (!link) {
            lastMessage = I18n.t("Вставь VLESS-ссылку.", "Paste a VLESS share link.");
            return;
        }
        if (profileNames.indexOf(profile) >= 0) {
            lastMessage = I18n.t(
                "VPN с таким именем уже есть. Выбери другое имя, чтобы не перезаписать профиль.",
                "A VPN with this name already exists. Choose another name so the saved profile is not replaced."
            );
            return;
        }

        if (pendingImportGroupId === "__new__" && !newImportGroupName.trim()) {
            lastMessage = I18n.t("Введи название новой группы.", "Enter a name for the new group.");
            return;
        }

        pendingImportName = profile;
        pendingImportLink = link;
        busy = true;
        lastMessage = "";

        if (selectedMode === "tun") {
            // System profiles are named independently and never replace default implicitly.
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
        icon: ""
        checked: root.barOpen
        accent: false
        onClicked: popup.toggle()
    }

    Item {
        id: barAura
        anchors.centerIn: pixelButton
        width: Skin.px(78)
        height: Skin.px(78)
        clip: false
        visible: !root.mac && root.auraEnabled && root.auraActive

        Rectangle {
            id: barAuraHalo
            width: Skin.px(34)
            height: width
            anchors.centerIn: parent
            radius: width / 2
            color: Qt.alpha(Skin.accent, 0.18)
        }

        Rectangle {
            id: barAuraRing
            width: Skin.px(30)
            height: width
            anchors.centerIn: parent
            radius: width / 2
            color: "transparent"
            border.width: 1
            border.color: Skin.accent
            opacity: 0
        }

        SequentialAnimation {
            running: barAura.visible
            loops: Animation.Infinite
            NumberAnimation {
                target: barAuraRing
                property: "scale"
                from: 0.72
                to: 1.65
                duration: 850
                easing.type: Easing.OutCubic
            }
        }
        SequentialAnimation {
            running: barAura.visible
            loops: Animation.Infinite
            NumberAnimation {
                target: barAuraRing
                property: "opacity"
                from: 0.7
                to: 0
                duration: 850
            }
        }
    }

    GlowShield {
        visible: !root.mac
        anchors.centerIn: pixelButton
        iconPixel: Skin.px(2)
        tint: Skin.accent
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
            color: root.connected ? Skin.accent : Skin.textFaint
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    MouseArea {
        visible: root.mac
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: popup.toggle()
    }

    GlowPopup {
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

                        GlowShield {
                            anchors.centerIn: parent
                            iconPixel: Skin.px(1)
                            tint: Skin.accent
                        }
                    }

                    PxButton {
                        width: Skin.px(34)
                        height: Skin.px(34)
                        anchors.horizontalCenter: parent.horizontalCenter
                        flat: true
                        compact: true
                        icon: "wifi"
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
                        icon: "gear"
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

                    Flickable {
                        id: groupScroller
                        visible: true
                        width: parent.width
                        height: parent.height - Skin.px(67)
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
                                            width: parent.width - Skin.px(112)
                                            height: parent.height

                                            PxText {
                                                anchors.fill: parent
                                                visible: root.editingGroupId !== groupDelegate.groupData.id
                                                text: groupDelegate.groupData.name
                                                color: root.selectedGroupId === groupDelegate.groupData.id ? Skin.accent : Skin.ink(root.screenName)
                                                font.bold: true
                                                verticalAlignment: Text.AlignVCenter
                                                elide: Text.ElideRight
                                            }

                                            PxField {
                                                id: groupNameField
                                                anchors.fill: parent
                                                visible: root.editingGroupId === groupDelegate.groupData.id
                                                keepFocus: true
                                                text: root.editingGroupName
                                                placeholder: I18n.t("Название группы", "Group name")
                                                onEdited: root.editingGroupName = text
                                                onVisibleChanged: {
                                                    if (visible)
                                                        Qt.callLater(() => groupNameField.focusField());
                                                }
                                                Keys.onReturnPressed: root.commitGroupRename()
                                                Keys.onEscapePressed: root.cancelGroupRename()
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                visible: root.editingGroupId !== groupDelegate.groupData.id
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.chooseGroup(groupDelegate.groupData.id)
                                                onDoubleClicked: root.beginRenameGroup(groupDelegate.groupData)
                                            }
                                        }

                                        PxText {
                                            kind: "tiny"
                                            text: String(groupDelegate.groupData.profiles.length)
                                            color: Skin.textDim
                                            verticalAlignment: Text.AlignVCenter
                                        }

                                        PxButton {
                                            compact: true
                                            flat: true
                                            icon: "check"
                                            visible: root.editingGroupId === groupDelegate.groupData.id
                                            onClicked: root.commitGroupRename()
                                        }

                                        PxButton {
                                            compact: true
                                            flat: true
                                            icon: "close"
                                            visible: root.profileGroups.length > 1 && root.editingGroupId !== groupDelegate.groupData.id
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

                                                MouseArea {
                                                    anchors.fill: parent
                                                    z: 0
                                                    enabled: !root.busy && !root.pingBusy
                                                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                    onClicked: {
                                                        root.chooseGroup(groupDelegate.groupData.id);
                                                        root.chooseProfile(profileName);
                                                    }
                                                }

                                                Row {
                                                    z: 1
                                                    anchors.fill: parent
                                                    anchors.leftMargin: Skin.px(9)
                                                    anchors.rightMargin: Skin.px(8)
                                                    spacing: Skin.px(8)

                                                    GlowServerIcon {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        iconPixel: Skin.px(1)
                                                        tint: Skin.accent
                                                    }
                                                    PxText {
                                                        id: profileLabel
                                                        text: profileName
                                                        color: Skin.ink(root.screenName)
                                                        verticalAlignment: Text.AlignVCenter
                                                        elide: Text.ElideRight
                                                        width: parent.width - Skin.px(140)
                                                    }
                                                    PxText {
                                                        kind: "tiny"
                                                        width: Skin.px(38)
                                                        text: root.pingResults[profileName] || ""
                                                        color: Skin.textDim
                                                        horizontalAlignment: Text.AlignRight
                                                        verticalAlignment: Text.AlignVCenter
                                                    }
                                                    PxButton {
                                                        width: Skin.px(24)
                                                        compact: true
                                                        flat: true
                                                        icon: "chevron-right"
                                                        visible: root.selectedGroupId !== groupDelegate.groupData.id
                                                        onClicked: root.assignProfileToGroup(profileName, root.selectedGroupId)
                                                    }
                                                    PxButton {
                                                        width: Skin.px(24)
                                                        compact: true
                                                        flat: true
                                                        icon: ""
                                                        enabled: !root.busy && !root.pingBusy
                                                            && !(profileName === root.selectedProfile && (root.connected || root.autostartEnabled))
                                                        onClicked: root.askRemoveProfile(profileName)

                                                        GlowTrashIcon {
                                                            anchors.centerIn: parent
                                                            iconPixel: Skin.px(1)
                                                            tint: Skin.warn
                                                        }
                                                    }
                                                }

                                            }
                                        }

                                        PxText {
                        kind: "tiny"
                                            visible: groupDelegate.groupData.profiles.length === 0
                                            text: I18n.t("В этой группе пока пусто", "No servers in this group yet")
                                            color: Skin.textFaint
                                            leftPadding: Skin.px(34)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    PxText {
                        kind: "tiny"
                        visible: root.profileNames.length === 0
                        width: parent.width
                        text: I18n.t("Добавь VLESS-профиль кнопкой «+» выше.", "Import a VLESS profile with the + button above.")
                        color: Skin.textDim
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
                            color: root.connected ? Qt.alpha(Skin.accent, 0.16) : root.busy ? Qt.alpha(Skin.warn, 0.16) : Theme.panelAlt
                            Row {
                                anchors.centerIn: parent
                                spacing: Skin.px(5)
                                Rectangle {
                                    width: Skin.px(7)
                                    height: width
                                    radius: Skin.radius
                                    color: root.connected ? Skin.accent : root.busy ? Skin.warn : Skin.textFaint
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
                                    color: root.connected ? Skin.accent : root.busy ? Skin.warn : Skin.ink(root.screenName)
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
                        pixelColor: Qt.alpha(Skin.accent, 0.14)

                        Item {
                            id: auraLayer
                            anchors.centerIn: parent
                            width: Skin.px(138)
                            height: Skin.px(138)
                            visible: root.auraEnabled && root.auraActive

                            Rectangle {
                                id: auraHalo
                                width: Skin.px(88)
                                height: width
                                anchors.centerIn: parent
                                radius: width / 2
                                color: Qt.alpha(Skin.accent, 0.14)
                            }

                            Rectangle {
                                id: auraRing
                                width: Skin.px(76)
                                height: width
                                anchors.centerIn: parent
                                radius: width / 2
                                color: "transparent"
                                border.width: Skin.px(2)
                                border.color: Skin.accent
                                opacity: 0
                            }

                            Rectangle {
                                id: auraRingSecond
                                width: Skin.px(76)
                                height: width
                                anchors.centerIn: parent
                                radius: width / 2
                                color: "transparent"
                                border.width: Skin.px(1)
                                border.color: Skin.accent
                                opacity: 0
                            }

                            SequentialAnimation {
                                running: auraLayer.visible
                                loops: Animation.Infinite
                                NumberAnimation {
                                    target: auraRing
                                    property: "scale"
                                    from: 0.72
                                    to: 1.5
                                    duration: 950
                                    easing.type: Easing.OutCubic
                                }
                            }
                            SequentialAnimation {
                                running: auraLayer.visible
                                loops: Animation.Infinite
                                NumberAnimation {
                                    target: auraRing
                                    property: "opacity"
                                    from: 0.65
                                    to: 0
                                    duration: 950
                                }
                            }
                            SequentialAnimation {
                                running: auraLayer.visible
                                loops: Animation.Infinite
                                PauseAnimation { duration: 380 }
                                NumberAnimation {
                                    target: auraRingSecond
                                    property: "scale"
                                    from: 0.72
                                    to: 1.5
                                    duration: 950
                                    easing.type: Easing.OutCubic
                                }
                            }
                            SequentialAnimation {
                                running: auraLayer.visible
                                loops: Animation.Infinite
                                PauseAnimation { duration: 380 }
                                NumberAnimation {
                                    target: auraRingSecond
                                    property: "opacity"
                                    from: 0.45
                                    to: 0
                                    duration: 950
                                }
                            }
                        }

                        GlowShield {
                            anchors.centerIn: parent
                            iconPixel: Skin.px(3)
                            tint: Skin.accent
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: !root.busy && root.profileNames.indexOf(root.selectedProfile) >= 0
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
                        font.bold: true
                        horizontalAlignment: Text.AlignHCenter
                    }

                    PxText {
                        kind: "tiny"
                        width: parent.width
                        text: root.selectedProfile + (root.selectedMode === "tun" ? " · TUN" : " · System Proxy")
                        color: Skin.textDim
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideMiddle
                    }

                    PxButton {
                        width: parent.width
                        compact: true
                        flat: true
                        text: root.pingBusy
                            ? I18n.t("Проверка пинга…", "Checking ping…")
                            : I18n.t("Проверить пинг", "Check ping")
                        enabled: !root.busy && !root.pingBusy && root.profileNames.indexOf(root.selectedProfile) >= 0
                        onClicked: root.runPing(false)
                    }

                    PxText {
                        kind: "tiny"
                        visible: root.pingResults[root.selectedProfile] !== undefined
                        width: parent.width
                        text: I18n.t("Пинг: ", "Ping: ") + root.pingResults[root.selectedProfile]
                        color: Skin.accent
                        horizontalAlignment: Text.AlignHCenter
                    }

                    PxText {
                        kind: "tiny"
                        visible: root.connected
                        width: parent.width
                        text: I18n.t("Подключено · ", "Connected · ") + root.formattedConnectionTime()
                        color: Skin.accent
                        horizontalAlignment: Text.AlignHCenter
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
                        kind: "tiny"
                            id: modeCaption
                            text: I18n.t("Режим", "Mode")
                            color: Skin.textDim
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Item {
                            width: Math.max(0, parent.width - modeCaption.implicitWidth - modeValue.implicitWidth)
                            height: 1
                        }
                        PxText {
                        kind: "tiny"
                            id: modeValue
                            text: root.selectedMode === "tun" ? "TUN" : "System Proxy"
                            color: Skin.ink(root.screenName)
                            font.bold: true
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    PxText {
                        kind: "tiny"
                        visible: root.connected
                        width: parent.width
                        text: I18n.t(
                            "Состояние systemd активно; проверка доступности VPN-сервера в реальном времени пока не реализована.",
                            "The systemd service is active; continuous VPN reachability checks are not implemented yet."
                        )
                        color: Skin.textDim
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

                Flickable {
                    id: settingsScroller
                    anchors.fill: parent
                    clip: true
                    contentWidth: width
                    contentHeight: settingsColumn.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: settingsColumn
                        width: settingsScroller.width
                        spacing: Skin.px(12)

                    PxText {
                        kind: "title"
                        text: I18n.t("Настройки", "Settings")
                        color: Skin.ink(root.screenName)
                        font.bold: true
                    }

                    PxText {
                        text: I18n.t("Режим подключения", "Connection mode")
                        color: Skin.ink(root.screenName)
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
                                    "TUN направляет системный трафик через виртуальный сетевой интерфейс. Можно выбрать любой сохранённый системный профиль. Для работы нужно разрешение Polkit.",
                                    "TUN routes system traffic through a virtual network interface and covers applications that ignore the system proxy. Select any saved system profile. Polkit authorization is required."
                                )
                                : I18n.t(
                                    "System Proxy включает локальный HTTP/SOCKS-прокси и системные настройки прокси рабочего стола. Некоторые приложения могут игнорировать системный прокси.",
                                    "System Proxy starts a local HTTP/SOCKS proxy and updates the desktop proxy settings. Some applications may ignore the system proxy."
                                )
                            color: Skin.textDim
                            wrapMode: Text.WordWrap
                        }
                    }

                    PxText {
                        text: I18n.t("Профиль", "Profile")
                        color: Skin.ink(root.screenName)
                        font.bold: true
                    }

                    PxCombo {
                        width: parent.width
                        visible: true
                        model: root.profileNames.map(name => ({ label: name, value: name }))
                        currentValue: root.selectedProfile
                        enabled: !root.busy && !root.pingBusy
                        placeholder: I18n.t("Нет сохранённых профилей", "No saved profiles")
                        onActivated: value => root.chooseProfile(value)
                    }

                    PxText {
                        width: parent.width
                        visible: root.selectedMode === "tun" && !root.connected
                        text: I18n.t("Выбранный TUN-профиль будет активирован при следующем подключении.", "The selected TUN profile is activated on the next connection.")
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

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Skin.separator
                    }

                    PxText {
                        text: I18n.t("Эффекты подключения", "Connection effects")
                        color: Skin.ink(root.screenName)
                        font.bold: true
                    }

                    Row {
                        width: parent.width
                        spacing: Skin.px(8)
                        PxText {
                            width: parent.width - Skin.px(94)
                            text: I18n.t("Аура на 4 секунды", "4-second aura")
                            color: Skin.textDim
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        PxButton {
                            compact: true
                            flat: true
                            text: root.auraEnabled ? I18n.t("ВКЛ", "ON") : I18n.t("ВЫКЛ", "OFF")
                            checked: root.auraEnabled
                            onClicked: root.setAuraEnabled(!root.auraEnabled)
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: Skin.px(8)
                        PxText {
                            width: parent.width - Skin.px(94)
                            text: I18n.t("Фонк при подключении · 4 сек.", "Phonk on connect · 4 sec.")
                            color: Skin.textDim
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        PxButton {
                            compact: true
                            flat: true
                            text: root.phonkEnabled ? I18n.t("ВКЛ", "ON") : I18n.t("ВЫКЛ", "OFF")
                            checked: root.phonkEnabled
                            onClicked: root.setPhonkEnabled(!root.phonkEnabled)
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Skin.separator
                    }

                    PxText {
                        text: I18n.t("Управление", "Management")
                        color: Skin.ink(root.screenName)
                        font.bold: true
                    }

                    PxText {
                        text: I18n.t(
                            "Сейчас Glow использует sing-box. Xray, tun2proxy и собственное TUN-ядро требуют отдельных backend и пока не переключаются.",
                            "Glow currently uses sing-box. Xray, tun2proxy and a built-in TUN engine need separate backends and cannot be switched yet."
                        )
                        color: Skin.textDim
                        wrapMode: Text.WordWrap
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Skin.separator
                    }

                    PxText {
                        text: I18n.t("Автозапуск", "Autostart")
                        color: Skin.ink(root.screenName)
                        font.bold: true
                    }

                    Row {
                        width: parent.width
                        spacing: Skin.px(8)
                        PxText {
                            width: parent.width - Skin.px(94)
                            text: root.selectedMode === "tun"
                                ? I18n.t("При загрузке компьютера", "At computer startup")
                                : I18n.t("При входе в рабочий стол", "At desktop login")
                            color: Skin.textDim
                            anchors.verticalCenter: parent.verticalCenter
                            wrapMode: Text.WordWrap
                        }
                        PxButton {
                            compact: true
                            flat: true
                            text: root.autostartEnabled ? I18n.t("ВКЛ", "ON") : I18n.t("ВЫКЛ", "OFF")
                            checked: root.autostartEnabled
                            enabled: !root.busy && !root.pingBusy && root.profileNames.indexOf(root.selectedProfile) >= 0
                            onClicked: root.setAutostart(!root.autostartEnabled)
                        }
                    }

                    PxText {
                        kind: "tiny"
                        width: parent.width
                        text: root.selectedMode === "tun"
                            ? I18n.t("TUN запускается системной службой ещё до входа в аккаунт.", "TUN starts as a system service before you log in.")
                            : I18n.t("System Proxy запускается вместе с пользовательской сессией.", "System Proxy starts with your desktop user session.")
                        color: Skin.textFaint
                        wrapMode: Text.WordWrap
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Skin.separator
                    }

                    PxText {
                        text: I18n.t("Проверка задержки", "Latency check")
                        color: Skin.ink(root.screenName)
                        font.bold: true
                    }

                    Row {
                        width: parent.width
                        spacing: Skin.px(6)
                        PxButton {
                            compact: true
                            flat: true
                            text: I18n.t("Выбранный VPN", "Selected VPN")
                            enabled: !root.pingBusy && root.profileNames.indexOf(root.selectedProfile) >= 0
                            onClicked: root.runPing(false)
                        }
                        PxButton {
                            compact: true
                            flat: true
                            text: I18n.t("Все VPN", "All VPNs")
                            enabled: !root.pingBusy && root.profileNames.length > 0
                            onClicked: root.runPing(true)
                        }
                    }

                    PxText {
                        kind: "tiny"
                        visible: root.pingBusy
                        text: I18n.t("Проверка соединений…", "Testing connections…")
                        color: Skin.textDim
                    }

                    PxText {
                        kind: "tiny"
                        visible: root.pingResultsText !== ""
                        width: parent.width
                        text: root.pingResultsText
                        color: Skin.accent
                        wrapMode: Text.WordWrap
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Skin.separator
                    }

                    PxButton {
                        flat: true
                        compact: true
                        text: I18n.t("Перезапустить ядро", "Restart core")
                        enabled: root.connected && !root.busy
                        onClicked: root.restartCore()
                    }

                    PxButton {
                        flat: true
                        compact: true
                        text: I18n.t("Перезапустить Glow / AngelOS", "Restart Glow / AngelOS")
                        enabled: !root.busy
                        onClicked: root.restartAngelOS()
                    }

                    PxText {
                        kind: "tiny"
                        text: I18n.t(
                            "Перезапуск интерфейса перезагрузит оболочку AngelOS целиком, не только плагин Glow.",
                            "Restarting the interface reloads the whole AngelOS shell, not just the Glow plugin."
                        )
                        color: Skin.textFaint
                        wrapMode: Text.WordWrap
                    }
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
                        font.bold: true
                    }
                    PxText {
                        kind: "body"
                        text: I18n.t("VPN для AngelOS", "VPN for AngelOS")
                        color: Skin.textDim
                    }
                    Rectangle { width: parent.width; height: 1; color: Skin.separator }
                    PxText {
                        text: I18n.t(
                            "Нативный плагин Quickshell. Rust управляет профилями и sing-box, а этот popup отвечает за интерфейс.",
                            "A native Quickshell plugin. Rust manages profiles and sing-box; this popup provides the interface."
                        )
                        color: Skin.textDim
                        wrapMode: Text.WordWrap
                    }
                    PxText {
                        kind: "tiny"
                        text: "AngelOS · Quickshell · sing-box"
                        color: Skin.textFaint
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
            if (root.profilesRequestedMode !== root.selectedMode) {
                root.profileRefreshPending = true;
            } else {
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

            if (root.profileRefreshPending) {
                root.profileRefreshPending = false;
                Qt.callLater(root.refreshProfiles);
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
            const importedName = root.pendingImportName;
            root.busy = false;
            root.pendingImportLink = "";
            root.pendingImportName = "";
            root.vlessLink = "";
            if (exitCode === 0) {
                root.lastMessage = I18n.t(
                    "VPN-профиль сохранён в системном хранилище.",
                    "VPN profile saved in the system profile store."
                );
                root.newProfileName = importedName;
                root.assignImportedProfileToGroup(importedName);
                if (!root.connected)
                    root.chooseProfile(importedName);
                else
                    root.lastMessage = I18n.t(
                        "VPN добавлен в группу. Для переключения просто выбери его в списке серверов.",
                        "VPN added to the group. Select it in the server list whenever you want to switch."
                    );
                root.refreshProfiles();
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
            const wasConnected = root.connected;
            const wasInitialized = root.statusInitialized;
            root.serviceState = state;
            root.connected = exitCode === 0 && state === "active";
            if (root.connected && (!wasInitialized || !wasConnected)) {
                if (wasInitialized)
                    root.showConnectionEffect();
                root.connectedSeconds = 0;
                root.refreshConnectionTime();
            } else if (!root.connected) {
                root.connectedSeconds = 0;
            }
            root.statusInitialized = true;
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
        id: connectionTimeProcess
        stdout: StdioCollector { id: connectionTimeOutput }
        onExited: exitCode => {
            if (exitCode !== 0 || !root.connected)
                return;
            const values = connectionTimeOutput.text.trim().split(/\r?\n/);
            const activeUsec = Number(values[0]);
            const uptime = Number((values[1] || "").trim().split(/\s+/)[0]);
            if (Number.isFinite(activeUsec) && Number.isFinite(uptime) && activeUsec > 0 && uptime > 0)
                root.connectedSeconds = Math.max(0, Math.floor(uptime - activeUsec / 1000000));
        }
    }

    Process {
        id: autostartStatusProcess
        stdout: StdioCollector { id: autostartStatusOutput }
        onExited: exitCode => {
            const state = autostartStatusOutput.text.trim();
            root.autostartEnabled = exitCode === 0 && (state === "enabled" || state === "enabled-runtime");
        }
    }

    Process {
        id: autostartProcess
        stdout: StdioCollector { id: autostartOutput }
        stderr: StdioCollector { id: autostartError }
        onExited: exitCode => {
            root.busy = false;
            if (exitCode === 0) {
                root.autostartEnabled = root.pendingAutostart;
                root.lastMessage = "";
            } else {
                root.lastMessage = autostartError.text.trim() || autostartOutput.text.trim() || I18n.t("Не удалось изменить автозапуск.", "Could not change autostart.");
            }
            Qt.callLater(root.refreshAutostart);
        }
    }

    Process {
        id: systemProfileProcess
        stdout: StdioCollector { id: systemProfileOutput }
        stderr: StdioCollector { id: systemProfileError }
        onExited: exitCode => {
            if (exitCode === 0) {
                actionProcess.exec([
                    "systemctl",
                    root.switchingProfile ? "restart" : "start",
                    "glow.service"
                ]);
            } else {
                if (root.switchingProfile) {
                    root.switchingProfile = false;
                    root.selectedProfile = root.previousSelectedProfile;
                    root.savePreference("tun_profile", root.selectedProfile);
                }
                root.busy = false;
                root.lastMessage = systemProfileError.text.trim() || systemProfileOutput.text.trim() || I18n.t("Не удалось выбрать TUN-профиль.", "Could not select the TUN profile.");
                root.refreshStatus();
            }
        }
    }

    Process {
        id: pingProcess
        stdout: StdioCollector { id: pingOutput }
        stderr: StdioCollector { id: pingError }
        onExited: exitCode => {
            root.pingBusy = false;
            const raw = pingOutput.text.trim();
            const lines = raw.split(/\r?\n/).filter(line => line.length > 0);
            const nextResults = {};
            root.pingResultsText = lines.map(line => {
                const columns = line.split("\t");
                if (columns.length >= 3 && columns[1] === "ERROR") {
                    const detail = columns.slice(2).join(" ").trim();
                    nextResults[columns[0]] = "ERR";
                    return columns[0] + " — " + (detail || I18n.t("нет ответа", "unreachable"));
                }
                const value = columns.slice(1).join(" ").trim();
                nextResults[columns[0]] = value || "ERR";
                return columns[0] + " — " + (value || I18n.t("нет результата", "no result"));
            }).join("\n");
            root.pingResults = nextResults;
            if (Object.keys(nextResults).some(name => nextResults[name] === "ERR"))
                root.lastMessage = root.pingResultsText;

            if (root.pingResultsText === "") {
                const detail = pingError.text.trim();
                root.pingResultsText = detail || I18n.t(
                    "Команда проверки пинга не вернула результат.",
                    "The latency command returned no result."
                );
                root.lastMessage = root.pingResultsText;
            }

            if (root.pendingPingReopen) {
                root.pendingPingReopen = false;
                Qt.callLater(() => popup.visible = true);
            }
        }
    }

    Process {
        id: actionProcess
        stdout: StdioCollector { id: actionOutput }
        stderr: StdioCollector { id: actionError }
        onExited: exitCode => {
            if (root.switchingProfile) {
                root.switchingProfile = false;
                if (exitCode !== 0) {
                    root.selectedProfile = root.previousSelectedProfile;
                    root.savePreference("tun_profile", root.selectedProfile);
                } else {
                    root.connectedSeconds = 0;
                    Qt.callLater(root.refreshConnectionTime);
                }
            }
            root.busy = false;
            if (exitCode !== 0)
                root.lastMessage = actionError.text.trim() || actionOutput.text.trim() || I18n.t("Команда завершилась с ошибкой.", "The command failed.");
            else
                root.lastMessage = "";
            Qt.callLater(root.refreshStatus);
            Qt.callLater(root.refreshAutostart);
        }
    }

    Process {
        id: profileSwitchProcess
        stdout: StdioCollector { id: profileSwitchOutput }
        stderr: StdioCollector { id: profileSwitchError }
        onExited: exitCode => {
            root.busy = false;
            if (exitCode !== 0) {
                root.selectedProfile = root.previousSelectedProfile;
                root.savePreference("profile", root.selectedProfile);
                root.lastMessage = profileSwitchError.text.trim() || profileSwitchOutput.text.trim() || I18n.t(
                    "Не удалось переключить VPN. Предыдущее подключение восстановлено, если сервер доступен.",
                    "Could not switch VPN. The previous connection was restored when reachable."
                );
            } else {
                root.connectedSeconds = 0;
                root.lastMessage = "";
                Qt.callLater(root.refreshConnectionTime);
            }
            Qt.callLater(root.refreshStatus);
            Qt.callLater(root.refreshAutostart);
        }
    }

    Process {
        id: deleteProfileProcess
        stdout: StdioCollector { id: deleteProfileOutput }
        stderr: StdioCollector { id: deleteProfileError }
        onExited: exitCode => root.finishProfileRemoval(
            exitCode, deleteProfileOutput.text, deleteProfileError.text
        )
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
                root.assignImportedProfileToGroup(importedName);
                if (!root.connected)
                    root.chooseProfile(importedName);
                else
                    root.lastMessage = I18n.t(
                        "VPN добавлен в группу. Для переключения просто выбери его в списке серверов.",
                        "VPN added to the group. Select it in the server list whenever you want to switch."
                    );
                root.refreshProfiles();
            } else {
                root.lastMessage = importError.text.trim() || importOutput.text.trim() || I18n.t("Не удалось сохранить профиль.", "Could not save the profile.");
            }
        }
    }

    Timer {
        id: auraTimer
        interval: 4000
        repeat: false
        onTriggered: root.auraActive = false
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.connected
        onTriggered: root.connectedSeconds += 1
    }

    Timer {
        id: systemProfileDelay
        interval: 250
        repeat: false
        onTriggered: systemProfileProcess.exec([
            "pkexec", "/usr/bin/glow", "select-system-profile", "--profile", root.selectedProfile
        ])
    }

    Timer {
        id: autostartDelay
        interval: 250
        repeat: false
        onTriggered: autostartProcess.exec([
            "pkexec", "/usr/bin/glow", "autostart",
            "--profile", root.selectedProfile,
            root.pendingAutostart ? "--enable" : "--disable"
        ])
    }

    Timer {
        id: pingDelay
        interval: 250
        repeat: false
        onTriggered: pingProcess.exec(root.pendingPingCommand)
    }

    Timer {
        id: deleteProfileDelay
        interval: 250
        repeat: false
        onTriggered: deleteProfileProcess.exec([
            "pkexec", "/usr/bin/glow", "remove-profile",
            "--system", "--name", root.pendingDeleteProfile
        ])
    }

    Process {
        id: soundProcess
    }

    Timer {
        id: shellRestartDelay
        interval: 350
        repeat: false
        onTriggered: shellRestartProcess.exec([
            "qs", "-c", "angelos", "ipc", "call", "angelos", "reload"
        ])
    }

    Process {
        id: shellRestartProcess
        onExited: exitCode => {
            if (exitCode !== 0)
                root.lastMessage = I18n.t("Не удалось перезапустить AngelOS.", "Could not reload AngelOS.");
        }
    }

    // Ask Polkit only after the text-entry overlay has disappeared.
    Timer {
        id: tunImportDelay
        interval: 250
        repeat: false
        onTriggered: tunImporter.exec([
            "pkexec", "/usr/bin/glow", "import",
            "--system", "--name", root.pendingImportName, "--stdin"
        ])
    }

    // Explicit confirmation overlay for destructive profile removal.
    PanelWindow {
        id: deleteConfirmWindow
        screen: root.barWindow && root.barWindow.screen ? root.barWindow.screen : null
        visible: root.deleteConfirmOpen
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        color: "#66000000"
        WlrLayershell.namespace: "glow-delete-confirm"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        PxWindow {
            id: deleteConfirmDialog
            z: 1
            anchors.centerIn: parent
            width: Skin.px(310)
            height: titleHeight + deleteConfirmColumn.implicitHeight + Skin.px(24)
            title: I18n.t("Удалить сервер", "Remove server")
            icon: "shield"
            onCloseClicked: root.cancelRemoveProfile()

            Column {
                id: deleteConfirmColumn
                width: parent.width
                spacing: Skin.px(8)

                Item {
                    width: parent.width
                    height: Skin.px(34)
                    GlowTrashIcon {
                        anchors.centerIn: parent
                        iconPixel: Skin.px(2)
                        tint: Skin.warn
                    }
                }

                PxText {
                    width: parent.width
                    kind: "title"
                    text: I18n.t("Вы точно хотите удалить?", "Are you sure you want to delete it?")
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                }

                PxText {
                    width: parent.width
                    kind: "tiny"
                    color: Skin.textDim
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: I18n.t(
                        "Сервер «" + root.pendingDeleteProfile + "» будет удалён из сохранённых VPN-профилей.",
                        "Server “" + root.pendingDeleteProfile + "” will be removed from your saved VPN profiles."
                    )
                }

                Row {
                    width: parent.width
                    spacing: Skin.px(6)

                    PxButton {
                        width: (parent.width - Skin.px(6)) / 2
                        text: I18n.t("Отмена", "Cancel")
                        onClicked: root.cancelRemoveProfile()
                    }

                    PxButton {
                        width: (parent.width - Skin.px(6)) / 2
                        danger: true
                        text: I18n.t("Удалить", "Delete")
                        enabled: !root.busy
                        onClicked: root.confirmRemoveProfile()
                    }
                }
            }
        }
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

            Rectangle {
                parent: importDialog.titleBar
                x: 0
                y: 0
                width: Skin.px(34)
                height: parent.height
                color: importDialog.titleBar.color
                z: 5
            }
            GlowShield {
                parent: importDialog.titleBar
                x: Theme.u * 3
                anchors.verticalCenter: importDialog.titleBar.verticalCenter
                iconPixel: Skin.px(1)
                tint: Skin.accent
                z: 6
            }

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
                        "TUN-профили хранятся отдельно в /etc/glow/profiles. Каждая ссылка получает собственное имя; существующие профили не заменяются.",
                        "TUN profiles are stored separately under /etc/glow/profiles. Each link gets its own name; existing profiles are not replaced."
                    )
                    color: Skin.textDim
                    kind: "tiny"
                    wrapMode: Text.WordWrap
                }
                PxField {
                    id: profileNameField
                    width: parent.width
                    visible: true
                    keepFocus: true
                    text: root.newProfileName
                    placeholder: I18n.t("Имя VPN (латиница)", "VPN name (Latin letters)")
                    onEdited: root.newProfileName = text
                }
                PxField {
                    id: vlessLinkField
                    width: parent.width
                    password: false
                    keepFocus: true
                    text: root.vlessLink
                    placeholder: I18n.t("Вставь VLESS-ссылку", "Paste VLESS link")
                    onEdited: root.vlessLink = text
                }
                PxText {
                    width: parent.width
                    text: I18n.t("Группа", "Group")
                    color: Skin.ink(root.screenName)
                    font.bold: true
                }
                PxCombo {
                    width: parent.width
                    model: [{
                        label: I18n.t("Создать новую группу…", "Create a new group…"),
                        value: "__new__"
                    }].concat(root.profileGroups.map(group => ({
                        label: group.name,
                        value: group.id
                    })))
                    currentValue: root.pendingImportGroupId
                    onActivated: value => {
                        root.pendingImportGroupId = value;
                        if (value === "__new__" && !root.newImportGroupName.trim())
                            root.newImportGroupName = I18n.t("Группа " + (root.profileGroups.length + 1), "Group " + (root.profileGroups.length + 1));
                    }
                }
                PxField {
                    width: parent.width
                    visible: root.pendingImportGroupId === "__new__"
                    keepFocus: true
                    text: root.newImportGroupName
                    placeholder: I18n.t("Название новой группы", "New group name")
                    onEdited: root.newImportGroupName = text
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
                        icon: "check"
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
        onTriggered: {
            root.refreshStatus();
            root.refreshAutostart();
        }
    }

    Component.onCompleted: {
        refreshProfiles();
        refreshStatus();
        refreshAutostart();
    }
}
