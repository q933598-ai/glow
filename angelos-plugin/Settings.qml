import QtQuick
import qs.config
import qs.services
import qs.widgets

Column {
    property var plugin
    width: parent ? parent.width : 400
    spacing: Skin.px(10)

    PxGroup {
        title: I18n.t("Glow VPN", "Glow VPN")
        icon: "shield"
        width: parent.width

        PxText {
            width: parent.width
            text: I18n.t(
                "Управляй подключением через щит Glow на панели. В popup можно выбрать режим, профиль, подключиться и добавить VLESS-ссылку.",
                "Control Glow from the shield icon in the panel. The popup lets you choose a mode and profile, connect, and import a VLESS link."
            )
            color: Skin.textDim
            wrapMode: Text.WordWrap
        }
    }

    PxGroup {
        title: I18n.t("System Proxy", "System Proxy")
        icon: "network"
        width: parent.width

        PxText {
            width: parent.width
            text: I18n.t(
                "Один раз установи user-unit из корня репозитория Glow. После этого панель сможет запускать и останавливать прокси-сессию без sudo.",
                "Install the user unit once from the Glow repository root. After that, the panel can start and stop proxy sessions without sudo."
            )
            color: Skin.textDim
            wrapMode: Text.WordWrap
        }
        PxText {
            width: parent.width
            text: "mkdir -p ~/.config/systemd/user\ninstall -Dm644 systemd/glow-user@.service ~/.config/systemd/user/glow-user@.service\nsystemctl --user daemon-reload"
            font.family: Skin.mono
            wrapMode: Text.WordWrap
        }
        PxText {
            width: parent.width
            text: I18n.t(
                "Добавь профиль кнопкой «Добавить VLESS-профиль» в popup. Ссылка передаётся Glow через stdin, а файл профиля хранится в ~/.config/glow/profiles с ограниченными правами.",
                "Add a profile with “Add VLESS profile” in the popup. The link is passed to Glow through stdin; the profile is stored under ~/.config/glow/profiles with restricted permissions."
            )
            color: Skin.textDim
            wrapMode: Text.WordWrap
        }
    }

    PxGroup {
        title: "TUN"
        icon: "route"
        width: parent.width

        PxText {
            width: parent.width
            text: I18n.t(
                "TUN управляется системным сервисом. Сначала сохрани системный профиль default и установи glow.service:",
                "TUN is managed by the system service. First save the system profile named default and install glow.service:"
            )
            color: Skin.textDim
            wrapMode: Text.WordWrap
        }
        PxText {
            width: parent.width
            text: "sudo glow import --system --name default\nsudo install -Dm644 systemd/glow.service /etc/systemd/system/glow.service\nsudo systemctl daemon-reload"
            font.family: Skin.mono
            wrapMode: Text.WordWrap
        }
        PxText {
            width: parent.width
            text: I18n.t(
                "После этого TUN можно включать из popup. AngelOS запросит права администратора через polkit. Системный профиль default отличается от пользовательских профилей System Proxy.",
                "After setup, TUN can be toggled from the popup. AngelOS requests administrator access through polkit. The system profile 'default' is separate from user profiles used by System Proxy."
            )
            color: Skin.textDim
            wrapMode: Text.WordWrap
        }
    }
}
