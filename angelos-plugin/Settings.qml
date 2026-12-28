import QtQuick
import qs.config
import qs.services
import qs.widgets

Column {
    property var plugin
    width: parent ? parent.width : 400
    spacing: Skin.px(10)

    PxGroup {
        title: "Glow"
        icon: "shield"
        width: parent.width
        PxText {
            width: parent.width
            text: I18n.t(
                "Плагин панели Glow. Подключение и настройки появятся после реализации IPC с системным демоном.",
                "Glow panel plugin. Connection controls will be enabled once daemon IPC is implemented."
            )
            color: Skin.textDim
            wrapMode: Text.WordWrap
        }
    }
}
