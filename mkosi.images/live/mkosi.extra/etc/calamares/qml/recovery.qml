// contextualprocess@recovery reads garudaRecovery
import io.calamares.core 1.0
import io.calamares.ui 1.0

import QtQuick 2.15
import QtQuick.Controls 2.10
import QtQuick.Layouts 1.3

Item {
    id: page

    function store() {
        Global.insert("garudaRecovery", box.checked ? "install" : "none")
    }

    function onActivate() {
        store()
    }

    Component.onCompleted: store()

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 16

        Label {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            font.bold: true
            font.pointSize: 14
            text: qsTr("Recovery")
        }

        Label {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: qsTr("If the installed system no longer starts, choose \"Garuda Linux recovery\" in the boot menu. It can boot or roll back to a btrfs snapshot, unlock the disk and open a shell in the installed system. It takes about 100 MB on the EFI system partition and updates with the system. To remove it later, uninstall the package garuda-recovery.")
        }

        CheckBox {
            id: box
            checked: true
            text: qsTr("Install the recovery")
            onCheckedChanged: page.store()
        }

        Item {
            Layout.fillHeight: true
        }
    }
}
