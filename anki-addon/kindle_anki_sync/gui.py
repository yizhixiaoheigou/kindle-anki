# Kindle Anki sync add-on: the part inside the Anki window.
# Copyright (c) 2026 yizhixiaoheigou. License: AGPL-3.0-or-later.
from __future__ import annotations

from concurrent.futures import Future
import errno
import os
from pathlib import Path
import sys
import threading
import time
from typing import Any, Callable

import anki.lang
from anki.errors import SyncError, SyncErrorKind
from aqt import gui_hooks, mw
from aqt.qt import (
    QAction,
    QBuffer,
    QDialog,
    QImage,
    QImageReader,
    QIODevice,
    QLabel,
    QListWidget,
    QListWidgetItem,
    QPushButton,
    Qt,
    QTimer,
    QVBoxLayout,
    qconnect,
)
from aqt.utils import askUser

from .engine import Engine, Ledger, PlainImages
from .server import DEFAULT_PORT, Devices, ServiceError, SyncServer
from .service import Service

USER_FILES = Path(__file__).resolve().parent / "user_files"
TASK_TIMEOUT = 300
MAX_IMAGE_SIDE = 1200
KEEP_AS_IS = {".png", ".jpg", ".jpeg", ".gif"}

ZH = {
    "Kindle Anki Sync…": "Kindle 同步…",
    "Kindle Anki Sync": "Kindle 同步",
    "On the Kindle: Tools → Kindle Anki → Sync with Anki. Enter this address:":
        "在 Kindle 上：工具 → Kindle Anki → 与 Anki 同步，填这个地址：",
    "Same Wi-Fi for both, and Anki must stay open while the Kindle syncs.":
        "两边要连同一个 Wi-Fi，Kindle 同步时 Anki 要开着。",
    "If Windows asks whether Anki may use the network, allow it, or the Kindle cannot connect.":
        "Windows 询问是否允许 Anki 使用网络时，请点「允许」，否则 Kindle 连不上。",
    "The sync service is not running: {}": "同步服务没有启动：{}",
    "The Kindle cannot sync now: another program on this computer uses port {}. Often it is a second Anki. "
    "Close it, then restart Anki. If that does not help, choose another port: Tools → Add-ons → Kindle Anki Sync → Config.":
        "Kindle 现在不能同步：这台电脑上的另一个程序占用了端口 {}，多半是又开了一个 Anki。"
        "请把它关掉，再重新打开 Anki。如果还不行，就换一个端口：工具 → 插件 → Kindle Anki Sync → 配置。",
    "last sync {}": "上次同步 {}",
    "paired {}": "配对于 {}",
    "Pair a new device": "配对新设备",
    "Pairing code (10 minutes, one device): {}": "配对码（10 分钟内有效，只能用一次）：{}",
    "The pairing code no longer works. Click Pair a new device for a new one.":
        "配对码已经失效。请点「配对新设备」换一个新的。",
    "Paired. Now choose the decks to fetch, on the Kindle or on the web page where you typed the code.": "配对成功。接下来选要取的牌组：在 Kindle 上，或在你填配对码的网页上。",
    "Remove selected device": "移除选中的设备",
    "Remove {}? It cannot sync again until you pair it again.": "移除「{}」吗？移除后它不能再同步，除非重新配对。",
    "Paired devices": "已配对的设备",
    "None yet": "还没有",
    "Anki is not logged in to AnkiWeb. Click Sync in the main window once, or your phone will not see the reviews.":
        "Anki 还没有登录 AnkiWeb。先在主窗口点一次「同步」登录，否则手机看不到 Kindle 上刷的卡。",
}


def tr(text: str) -> str:
    return ZH.get(text, text) if anki.lang.current_lang.startswith("zh") else text


class ScaledImages(PlainImages):
    """Large or unusual images become screen-sized JPEG or PNG."""

    def size(self, path: Path) -> tuple[int, int] | None:
        size = QImageReader(str(path)).size()
        return (size.width(), size.height()) if size.isValid() else super().size(path)

    def read(self, path: Path) -> bytes:
        size = self.size(path)
        small = size is not None and max(size) <= MAX_IMAGE_SIDE
        if small and path.suffix.lower() in KEEP_AS_IS:
            return super().read(path)
        image = QImage(str(path))
        if image.isNull():
            return super().read(path)
        if max(image.width(), image.height()) > MAX_IMAGE_SIDE:
            image = image.scaled(
                MAX_IMAGE_SIDE, MAX_IMAGE_SIDE,
                Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation,
            )
        buffer = QBuffer()
        buffer.open(QIODevice.OpenModeFlag.WriteOnly)
        if image.hasAlphaChannel():
            image.save(buffer, "PNG")
        else:
            image.save(buffer, "JPG", 85)
        return bytes(buffer.data())


class Controller:
    def __init__(self) -> None:
        self.devices = Devices(USER_FILES / "devices.json")
        self.ledger: Ledger | None = None
        self.engine: Engine | None = None
        self.server: SyncServer | None = None
        self.error = ""

    # -- called from server threads ----------------------------------------

    def _wait(self, start: Callable[[Callable[[Future], None]], None]) -> Any:
        """Run ``start`` on Anki's main thread and wait for its result."""
        done = threading.Event()
        box: list[Future] = []

        def finished(future: Future) -> None:
            box.append(future)
            done.set()

        def on_main() -> None:
            try:
                if mw.col is None or mw.col.db is None:
                    raise ServiceError(503, "anki_busy", "Anki is not ready; try again in a moment")
                start(finished)
            except Exception as error:
                future: Future = Future()
                future.set_exception(error)
                finished(future)

        mw.taskman.run_on_main(on_main)
        if not done.wait(TASK_TIMEOUT):
            raise ServiceError(503, "anki_busy", "Anki did not answer in time")
        return box[0].result()

    def run(self, task: Callable[[Engine], Any]) -> Any:
        def work() -> Any:
            if self.ledger is None:
                raise ServiceError(503, "anki_busy", "Anki is not ready; try again in a moment")
            if self.engine is None or self.engine.col is not mw.col:
                self.engine = Engine(mw.col, self.ledger, ScaledImages())
            return task(self.engine)

        # Anki runs tasks that use the collection one after another.
        return self._wait(lambda finished: mw.taskman.run_in_background(work, finished))

    def ankiweb(self, media: bool) -> str:
        """Have Anki sync the way its Sync button does, without dialogs."""

        def start(finished: Callable[[Future], None]) -> None:
            auth = mw.pm.sync_auth()
            if not auth:
                future: Future = Future()
                future.set_result(None)
                finished(future)
                return
            gui_hooks.sync_will_start()
            with_media = media and mw.pm.media_syncing_enabled()

            def synced(future: Future) -> None:
                mw.col._load_scheduler()
                mw.col.models._clear_cache()
                error = future.exception()
                if error is None:
                    out = future.result()
                    mw.pm.set_host_number(out.host_number)
                    if out.new_endpoint:
                        mw.pm.set_current_sync_url(out.new_endpoint)
                elif isinstance(error, SyncError) and error.kind is SyncErrorKind.AUTH:
                    mw.pm.clear_sync_auth()
                gui_hooks.sync_did_finish()
                finished(future)

            mw.taskman.run_in_background(lambda: mw.col.sync_collection(auth, with_media), synced)

        try:
            out = self._wait(start)
        except ServiceError:
            raise
        except Exception as error:
            print("kindle_anki_sync: AnkiWeb sync failed:", error)
            return "failed"
        if out is None:
            return "off"
        # Anything else asks which side to keep; that is the owner's choice.
        return "ok" if out.required == out.NO_CHANGES else "full_sync_needed"

    # -- main thread ---------------------------------------------------------

    def open(self) -> None:
        USER_FILES.mkdir(exist_ok=True)
        self.ledger = Ledger(USER_FILES / "reviews.db")
        service = _RefreshingService(self.run, self.ankiweb, lambda: mw.pm.name or "")
        config = mw.addonManager.getConfig(__name__) or {}
        try:
            self.server = SyncServer(service, self.devices, int(config.get("port") or DEFAULT_PORT))
            self.server.start()
            self.error = ""
        except (OSError, ValueError, OverflowError) as error:
            self.server, self.error = None, start_problem(error, config.get("port") or DEFAULT_PORT)

    def close(self) -> None:
        self.engine = None
        if self.server is not None:
            server, self.server = self.server, None
            # shutdown() waits for the accept loop only, not for requests.
            server.stop()
        if self.ledger is not None:
            ledger, self.ledger = self.ledger, None
            ledger.close()

    # Windows moves no folder with an open file in it, so an update or a removal
    # of this add-on would fail.
    def before_replacing(self, modules: list[str]) -> None:
        if mw.addonManager.addonFromModule(__name__) in modules:
            self.close()

    def after_replacing(self, module: str) -> None:
        # What is loaded goes on until Anki is restarted.
        if module == mw.addonManager.addonFromModule(__name__) and mw.col is not None and self.ledger is None:
            self.open()


class _RefreshingService(Service):
    def sync(self, body: dict[str, Any], device: str = "") -> dict[str, Any]:
        reply = super().sync(body, device)
        # Show the new counts, and drop a card the Kindle just answered.
        mw.taskman.run_on_main(lambda: mw.reset() if mw.col else None)
        return reply


def start_problem(error: Exception, port: Any) -> str:
    # Windows reports a port it keeps for itself as a missing permission.
    if isinstance(error, OSError) and error.errno in (errno.EADDRINUSE, errno.EACCES):
        return tr(
            "The Kindle cannot sync now: another program on this computer uses port {}. Often it is a second Anki. "
            "Close it, then restart Anki. If that does not help, choose another port: "
            "Tools → Add-ons → Kindle Anki Sync → Config.").format(port)
    return tr("The sync service is not running: {}").format(error)


def device_label(device: dict[str, Any]) -> str:
    # Two Kindles can have the same name; the one in use synced last.
    synced = int(device.get("synced") or 0)
    when = time.strftime("%Y-%m-%d %H:%M", time.localtime(synced or int(device.get("paired") or 0)))
    return f"{device.get('name') or 'Kindle'} · {tr('last sync {}' if synced else 'paired {}').format(when)}"


class SyncDialog(QDialog):
    def __init__(self, controller: Controller) -> None:
        super().__init__(mw)
        self.controller = controller
        self.setWindowTitle(tr("Kindle Anki Sync"))
        self.setMinimumWidth(460)
        layout = QVBoxLayout(self)
        if controller.server is None:
            problem = QLabel(controller.error)
            problem.setWordWrap(True)
            layout.addWidget(problem)
        else:
            from kindle_pack_server import lan_ip

            port = controller.server.port
            # In a container (anki-server/) only the owner knows the address.
            address = os.environ.get("KINDLE_ANKI_ADDRESS") or lan_ip()
            address += "" if port == DEFAULT_PORT else f":{port}"
            layout.addWidget(QLabel(tr(
                "On the Kindle: Tools → Kindle Anki → Sync with Anki. Enter this address:")))
            label = QLabel(f"<b style='font-size:20pt'>{address}</b>")
            label.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
            layout.addWidget(label)
            layout.addWidget(QLabel(tr("Same Wi-Fi for both, and Anki must stay open while the Kindle syncs.")))
            if sys.platform == "win32":
                firewall = QLabel(tr(
                    "If Windows asks whether Anki may use the network, allow it, or the Kindle cannot connect."))
                firewall.setWordWrap(True)
                layout.addWidget(firewall)
        if not mw.pm.sync_auth():
            warning = QLabel(tr(
                "Anki is not logged in to AnkiWeb. Click Sync in the main window once, or your phone will not see the reviews."))
            warning.setWordWrap(True)
            layout.addWidget(warning)
        self.code = QLabel("")
        pair = QPushButton(tr("Pair a new device"))
        pair.setEnabled(controller.server is not None)
        qconnect(pair.clicked, self._pair)
        layout.addWidget(pair)
        layout.addWidget(self.code)
        layout.addWidget(QLabel(tr("Paired devices")))
        self.list = QListWidget()
        layout.addWidget(self.list)
        self.remove = QPushButton(tr("Remove selected device"))
        self.remove.setAutoDefault(False)
        qconnect(self.remove.clicked, self._remove)
        layout.addWidget(self.remove)
        qconnect(self.list.itemSelectionChanged, self._selected)
        self.shown: list[tuple[str, str]] | None = None
        self.waiting = False
        self._refresh()
        # The Kindle pairs over the network while this window is open.
        self.timer = QTimer(self)
        qconnect(self.timer.timeout, self._refresh)
        self.timer.start(1000)
        # Anki's window owns this one and would keep it, timer and all.
        qconnect(self.finished, self.deleteLater)

    def _pair(self) -> None:
        code = self.controller.devices.new_code()
        self.waiting = True
        self.code.setText(tr("Pairing code (10 minutes, one device): {}").format(
            f"<b style='font-size:20pt'>{code}</b>"))

    def _refresh(self) -> None:
        # Asked before the devices: pairing uses the code up.
        expired = self.waiting and self.controller.devices.open_code() is None
        devices = self.controller.devices.list()
        rows = [(key, device_label(device)) for key, device in devices]
        if self.waiting and {key for key, _label in rows} - {key for key, _label in self.shown or []}:
            self.waiting = False
            self.code.setText(tr("Paired. Now choose the decks to fetch, on the Kindle or on the web page where you typed the code."))
        elif expired:
            self.waiting = False
            self.code.setText(tr("The pairing code no longer works. Click Pair a new device for a new one."))
        if rows == self.shown:
            return
        self.shown = rows
        # A sync changes a line; what was selected stays selected.
        selected = {item.data(Qt.ItemDataRole.UserRole) for item in self.list.selectedItems()}
        self.list.clear()
        for key, label in rows:
            item = QListWidgetItem(label)
            item.setData(Qt.ItemDataRole.UserRole, key)
            self.list.addItem(item)
            item.setSelected(key in selected)
        if not devices:
            item = QListWidgetItem(tr("None yet"))
            item.setFlags(Qt.ItemFlag.NoItemFlags)
            self.list.addItem(item)
        self._selected()

    def _selected(self) -> None:
        self.remove.setEnabled(bool(self.list.selectedItems()))

    def _remove(self) -> None:
        for item in self.list.selectedItems():
            key = item.data(Qt.ItemDataRole.UserRole)
            if askUser(tr("Remove {}? It cannot sync again until you pair it again.").format(item.text()),
                       parent=self, defaultno=True):
                self.controller.devices.remove(key)
                self._refresh()


controller: Controller | None = None


def setup() -> None:
    global controller
    controller = Controller()
    gui_hooks.profile_did_open.append(controller.open)
    gui_hooks.profile_will_close.append(controller.close)
    gui_hooks.addon_manager_will_install_addon.append(lambda _manager, module: controller.before_replacing([module]))
    gui_hooks.addon_manager_did_install_addon.append(lambda _manager, module: controller.after_replacing(module))
    gui_hooks.addons_dialog_will_delete_addons.append(lambda _dialog, modules: controller.before_replacing(modules))
    action = QAction(tr("Kindle Anki Sync…"), mw)
    qconnect(action.triggered, lambda: SyncDialog(controller).exec())
    mw.form.menuTools.addAction(action)
