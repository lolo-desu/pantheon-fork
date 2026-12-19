/*
 * IBus XWayland Cursor Scale — Fcitx5 Module Addon
 *
 * Workaround for fcitx/fcitx5#1711 on Wayland compositors without
 * zwp_input_method_v2 (e.g. Mutter 51 / Gala on elementary OS Pantheon 8)
 * when XWayland runs at HiDPI scale (xwayland-scaling-factor = 0 / 2x):
 *
 * - Wayland clients report caret rectangles via text-input-v3 to Gala.
 * - Gala forwards SetCursorLocation in Wayland logical coordinates (DIPs)
 *   to Fcitx5 over org.freedesktop.IBus (frontend="ibus", display="wayland:*").
 * - Fcitx5 ClassicUI renders its floating candidate popup via XcbUI in
 *   XWayland's scaled coordinate space (e.g. 4096x2304 for 2048x1152 logical),
 *   causing the popup to appear halved (up-and-left) unless cursor coords are
 *   mapped from Wayland logical output space to XWayland RandR output space.
 *
 * This module dynamically tracks Wayland logical outputs (via xdg-output-v1)
 * and XWayland RandR outputs (via xcb-randr) and maps IBus-on-Wayland cursor
 * rects per-output right before ClassicUI positions the popup, preserving
 * full razor-sharp HiDPI (2x / 186 DPI) XWayland rendering AND pixel-exact
 * cursor tracking on single- and multi-monitor setups.
 */

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

#include <fcitx-module/wayland/wayland_public.h>
#include <fcitx-module/xcb/xcb_public.h>
#include <fcitx-utils/log.h>
#include <fcitx-utils/rect.h>
#include <fcitx/addonfactory.h>
#include <fcitx/addoninstance.h>
#include <fcitx/addonmanager.h>
#include <fcitx/event.h>
#include <fcitx/inputcontext.h>
#include <fcitx/instance.h>

#include <wayland-client.h>
#include <xcb/randr.h>
#include <xcb/xcb.h>

extern "C" {
#include "xdg-output-unstable-v1-client-protocol.h"
}

namespace fcitx {

namespace {

struct OutputRect {
    std::string name;
    int x = 0;
    int y = 0;
    int w = 0;
    int h = 0;
};

struct WaylandOutputEntry {
    uint32_t globalId = 0;
    wl_output *wlOutput = nullptr;
    zxdg_output_v1 *xdgOutput = nullptr;
    std::string name;
    int x = 0;
    int y = 0;
    int w = 0;
    int h = 0;
    bool hasPos = false;
    bool hasSize = false;
};

} // namespace

class IBusXWaylandScale final : public AddonInstance {
private:
    Instance *instance_ = nullptr;
    FCITX_ADDON_DEPENDENCY_LOADER(wayland, instance_->addonManager());
    FCITX_ADDON_DEPENDENCY_LOADER(xcb, instance_->addonManager());

public:
    explicit IBusXWaylandScale(Instance *instance) : instance_(instance) {
        cursorWatcher_ = instance_->watchEvent(
            EventType::InputContextCursorRectChanged,
            EventWatcherPhase::PreInputMethod, [this](Event &event) {
                onCursorRectChanged(static_cast<CursorRectChangedEvent &>(event));
            });

        capWatcher_ = instance_->watchEvent(
            EventType::InputContextCapabilityChanged,
            EventWatcherPhase::PreInputMethod, [this](Event &event) {
                stripClientSideInputPanel(
                    static_cast<CapabilityChangedEvent &>(event).inputContext());
            });

        icCreatedWatcher_ = instance_->watchEvent(
            EventType::InputContextCreated,
            EventWatcherPhase::PreInputMethod, [this](Event &event) {
                stripClientSideInputPanel(
                    static_cast<InputContextEvent &>(event).inputContext());
            });

        if (auto *wl = wayland()) {
            wlCreated_ = wl->call<IWaylandModule::addConnectionCreatedCallback>(
                [this](const std::string &name, wl_display *display,
                       FocusGroup *) {
                    if (!wlDisplay_) {
                        attachWayland(name, display);
                    }
                });
            wlClosed_ = wl->call<IWaylandModule::addConnectionClosedCallback>(
                [this](const std::string &name, wl_display *display) {
                    if (wlDisplay_ == display && wlName_ == name) {
                        detachWayland();
                    }
                });
        }

        if (auto *x = xcb()) {
            xcbCreated_ = x->call<IXCBModule::addConnectionCreatedCallback>(
                [this](const std::string &name, xcb_connection_t *conn,
                       int screen, FocusGroup *) {
                    if (!xcbConn_) {
                        attachXcb(name, conn, screen);
                    }
                });
            xcbClosed_ = x->call<IXCBModule::addConnectionClosedCallback>(
                [this](const std::string &name, xcb_connection_t *conn) {
                    if (xcbConn_ == conn && xcbName_ == name) {
                        detachXcb();
                    }
                });
        }

        FCITX_INFO() << "ibusxwaylandscale: loaded";
    }

    ~IBusXWaylandScale() override {
        icCreatedWatcher_.reset();
        capWatcher_.reset();
        cursorWatcher_.reset();
        detachXcb();
        detachWayland();
    }

private:
    // ---------------- Wayland xdg-output tracking ----------------

    void attachWayland(const std::string &name, wl_display *display) {
        detachWayland();
        if (!display) {
            return;
        }
        wlName_ = name;
        wlDisplay_ = display;
        wlRegistry_ = wl_display_get_registry(display);
        if (!wlRegistry_) {
            wlDisplay_ = nullptr;
            return;
        }
        static const wl_registry_listener registryListener = {
            .global = &IBusXWaylandScale::onRegistryGlobal,
            .global_remove = &IBusXWaylandScale::onRegistryGlobalRemove,
        };
        wl_registry_add_listener(wlRegistry_, &registryListener, this);
        wl_display_flush(display);
    }

    void detachWayland() {
        for (auto &[id, entry] : wlOutputs_) {
            if (entry->xdgOutput) {
                zxdg_output_v1_destroy(entry->xdgOutput);
            }
            if (entry->wlOutput) {
                wl_output_destroy(entry->wlOutput);
            }
        }
        wlOutputs_.clear();
        if (xdgOutputMgr_) {
            zxdg_output_manager_v1_destroy(xdgOutputMgr_);
            xdgOutputMgr_ = nullptr;
        }
        if (wlRegistry_) {
            wl_registry_destroy(wlRegistry_);
            wlRegistry_ = nullptr;
        }
        wlDisplay_ = nullptr;
        wlName_.clear();
    }

    void bindXdgOutput(WaylandOutputEntry *entry) {
        if (!xdgOutputMgr_ || !entry->wlOutput || entry->xdgOutput) {
            return;
        }
        entry->xdgOutput =
            zxdg_output_manager_v1_get_xdg_output(xdgOutputMgr_, entry->wlOutput);
        if (!entry->xdgOutput) {
            return;
        }
        static const zxdg_output_v1_listener xdgListener = {
            .logical_position = &IBusXWaylandScale::onXdgLogicalPosition,
            .logical_size = &IBusXWaylandScale::onXdgLogicalSize,
            .done = &IBusXWaylandScale::onXdgDone,
            .name = &IBusXWaylandScale::onXdgName,
            .description = &IBusXWaylandScale::onXdgDescription,
        };
        zxdg_output_v1_add_listener(entry->xdgOutput, &xdgListener, entry);
    }

    static void onRegistryGlobal(void *data, wl_registry *registry, uint32_t id,
                                 const char *interface, uint32_t version) {
        auto *self = static_cast<IBusXWaylandScale *>(data);
        if (std::strcmp(interface, zxdg_output_manager_v1_interface.name) == 0) {
            if (!self->xdgOutputMgr_) {
                uint32_t bindVer = std::min<uint32_t>(version, 3);
                self->xdgOutputMgr_ = static_cast<zxdg_output_manager_v1 *>(
                    wl_registry_bind(registry, id,
                                     &zxdg_output_manager_v1_interface, bindVer));
                for (auto &[oid, entry] : self->wlOutputs_) {
                    self->bindXdgOutput(entry.get());
                }
                if (self->wlDisplay_) {
                    wl_display_flush(self->wlDisplay_);
                }
            }
        } else if (std::strcmp(interface, wl_output_interface.name) == 0) {
            uint32_t bindVer = std::min<uint32_t>(version, 4);
            auto entry = std::make_unique<WaylandOutputEntry>();
            entry->globalId = id;
            entry->wlOutput = static_cast<wl_output *>(
                wl_registry_bind(registry, id, &wl_output_interface, bindVer));
            static const wl_output_listener outputListener = {
                .geometry = &IBusXWaylandScale::onWlOutputGeometry,
                .mode = &IBusXWaylandScale::onWlOutputMode,
                .done = &IBusXWaylandScale::onWlOutputDone,
                .scale = &IBusXWaylandScale::onWlOutputScale,
                .name = &IBusXWaylandScale::onWlOutputName,
                .description = &IBusXWaylandScale::onWlOutputDescription,
            };
            wl_output_add_listener(entry->wlOutput, &outputListener, entry.get());
            self->bindXdgOutput(entry.get());
            self->wlOutputs_[id] = std::move(entry);
            if (self->wlDisplay_) {
                wl_display_flush(self->wlDisplay_);
            }
        }
    }

    static void onRegistryGlobalRemove(void *data, wl_registry *, uint32_t id) {
        auto *self = static_cast<IBusXWaylandScale *>(data);
        auto it = self->wlOutputs_.find(id);
        if (it != self->wlOutputs_.end()) {
            if (it->second->xdgOutput) {
                zxdg_output_v1_destroy(it->second->xdgOutput);
            }
            if (it->second->wlOutput) {
                wl_output_destroy(it->second->wlOutput);
            }
            self->wlOutputs_.erase(it);
        }
    }

    static void onWlOutputGeometry(void *, wl_output *, int32_t, int32_t,
                                   int32_t, int32_t, int32_t, const char *,
                                   const char *, int32_t) {}
    static void onWlOutputMode(void *, wl_output *, uint32_t, int32_t, int32_t,
                               int32_t) {}
    static void onWlOutputScale(void *, wl_output *, int32_t) {}
    static void onWlOutputName(void *data, wl_output *, const char *name) {
        auto *entry = static_cast<WaylandOutputEntry *>(data);
        if (name && entry->name.empty()) {
            entry->name = name;
        }
    }
    static void onWlOutputDescription(void *, wl_output *, const char *) {}
    static void onWlOutputDone(void *data, wl_output *) {
        auto *entry = static_cast<WaylandOutputEntry *>(data);
        if (entry->hasPos && entry->hasSize) {
            FCITX_INFO() << "ibusxwaylandscale: Wayland output " << entry->name
                         << " logical " << entry->w << "x" << entry->h << "+"
                         << entry->x << "+" << entry->y;
        }
    }

    static void onXdgLogicalPosition(void *data, zxdg_output_v1 *, int32_t x,
                                     int32_t y) {
        auto *entry = static_cast<WaylandOutputEntry *>(data);
        entry->x = x;
        entry->y = y;
        entry->hasPos = true;
    }

    static void onXdgLogicalSize(void *data, zxdg_output_v1 *, int32_t w,
                                 int32_t h) {
        auto *entry = static_cast<WaylandOutputEntry *>(data);
        entry->w = w;
        entry->h = h;
        entry->hasSize = true;
    }

    static void onXdgDone(void *, zxdg_output_v1 *) {}

    static void onXdgName(void *data, zxdg_output_v1 *, const char *name) {
        auto *entry = static_cast<WaylandOutputEntry *>(data);
        if (name) {
            entry->name = name;
        }
    }

    static void onXdgDescription(void *, zxdg_output_v1 *, const char *) {}

    // ---------------- XWayland RandR tracking ----------------

    void attachXcb(const std::string &name, xcb_connection_t *conn, int screen) {
        detachXcb();
        if (!conn) {
            return;
        }
        bool isXw = false;
        if (auto *x = xcb()) {
            isXw = x->call<IXCBModule::isXWayland>(name);
        }
        const auto *ext = xcb_get_extension_data(conn, &xcb_randr_id);
        if (!ext || !ext->present) {
            return;
        }

        xcb_screen_iterator_t iter =
            xcb_setup_roots_iterator(xcb_get_setup(conn));
        for (int i = 0; i < screen && iter.rem; ++i) {
            xcb_screen_next(&iter);
        }
        if (!iter.rem) {
            return;
        }

        xcbName_ = name;
        xcbConn_ = conn;
        xcbRoot_ = iter.data->root;
        randrFirstEvent_ = ext->first_event;

        xcb_randr_select_input(
            conn, xcbRoot_,
            XCB_RANDR_NOTIFY_MASK_SCREEN_CHANGE |
                XCB_RANDR_NOTIFY_MASK_OUTPUT_CHANGE |
                XCB_RANDR_NOTIFY_MASK_CRTC_CHANGE);
        xcb_flush(conn);

        if (auto *x = xcb()) {
            xcbFilter_ = x->call<IXCBModule::addEventFilter>(
                name, [this](xcb_connection_t *, xcb_generic_event_t *ev) {
                    if (!ev) {
                        return false;
                    }
                    uint8_t type = ev->response_type & ~0x80;
                    if (type == randrFirstEvent_ + XCB_RANDR_SCREEN_CHANGE_NOTIFY ||
                        type == randrFirstEvent_ + XCB_RANDR_NOTIFY) {
                        refreshXOutputs();
                    }
                    return false;
                });
        }

        FCITX_INFO() << "ibusxwaylandscale: attached XCB " << name
                     << " (isXWayland=" << isXw << ")";
        refreshXOutputs();
    }

    void detachXcb() {
        xcbFilter_.reset();
        xcbConn_ = nullptr;
        xcbRoot_ = XCB_NONE;
        xcbName_.clear();
        xOutputs_.clear();
    }

    void refreshXOutputs() {
        if (!xcbConn_ || xcbRoot_ == XCB_NONE) {
            return;
        }
        auto resCookie =
            xcb_randr_get_screen_resources_current(xcbConn_, xcbRoot_);
        auto *res =
            xcb_randr_get_screen_resources_current_reply(xcbConn_, resCookie, nullptr);
        if (!res) {
            return;
        }

        std::vector<OutputRect> updated;
        int nOut = xcb_randr_get_screen_resources_current_outputs_length(res);
        auto *outs = xcb_randr_get_screen_resources_current_outputs(res);
        for (int i = 0; i < nOut; ++i) {
            auto infoCookie =
                xcb_randr_get_output_info(xcbConn_, outs[i], res->config_timestamp);
            auto *info =
                xcb_randr_get_output_info_reply(xcbConn_, infoCookie, nullptr);
            if (!info) {
                continue;
            }
            if (info->connection == XCB_RANDR_CONNECTION_CONNECTED &&
                info->crtc != XCB_NONE) {
                auto crtcCookie =
                    xcb_randr_get_crtc_info(xcbConn_, info->crtc, res->config_timestamp);
                auto *crtc =
                    xcb_randr_get_crtc_info_reply(xcbConn_, crtcCookie, nullptr);
                if (crtc && crtc->width > 0 && crtc->height > 0) {
                    const char *namePtr =
                        reinterpret_cast<const char *>(xcb_randr_get_output_info_name(info));
                    int nameLen = xcb_randr_get_output_info_name_length(info);
                    OutputRect o;
                    o.name.assign(namePtr, nameLen);
                    o.x = crtc->x;
                    o.y = crtc->y;
                    o.w = crtc->width;
                    o.h = crtc->height;
                    FCITX_INFO() << "ibusxwaylandscale: XRandR output " << o.name
                                 << " " << o.w << "x" << o.h << "+" << o.x
                                 << "+" << o.y;
                    updated.push_back(std::move(o));
                }
                std::free(crtc);
            }
            std::free(info);
        }
        std::free(res);
        xOutputs_ = std::move(updated);
    }

    // ---------------- Cursor rect coordinate mapping ----------------

    std::optional<Rect> mapWaylandLogicalToXWayland(const Rect &r) const {
        if (wlOutputs_.empty() || xOutputs_.empty()) {
            return std::nullopt;
        }
        if (r.left() == 0 && r.top() == 0 && r.width() == 0 && r.height() == 0) {
            return std::nullopt;
        }

        const int cx = r.left() + r.width() / 2;
        const int cy = r.top() + r.height() / 2;

        const WaylandOutputEntry *bestWl = nullptr;
        long long bestDist2 = std::numeric_limits<long long>::max();

        for (const auto &[id, entry] : wlOutputs_) {
            if (!entry->hasPos || !entry->hasSize || entry->w <= 0 || entry->h <= 0) {
                continue;
            }
            int clampedX = std::clamp(cx, entry->x, entry->x + entry->w - 1);
            int clampedY = std::clamp(cy, entry->y, entry->y + entry->h - 1);
            long long dx = static_cast<long long>(cx - clampedX);
            long long dy = static_cast<long long>(cy - clampedY);
            long long d2 = dx * dx + dy * dy;
            if (d2 < bestDist2) {
                bestDist2 = d2;
                bestWl = entry.get();
                if (d2 == 0) {
                    break;
                }
            }
        }
        if (!bestWl) {
            return std::nullopt;
        }

        const OutputRect *matchedX = nullptr;
        for (const auto &xo : xOutputs_) {
            if (!bestWl->name.empty() && xo.name == bestWl->name) {
                matchedX = &xo;
                break;
            }
        }

        if (matchedX && matchedX->w > 0 && matchedX->h > 0) {
            double sx = static_cast<double>(matchedX->w) / static_cast<double>(bestWl->w);
            double sy = static_cast<double>(matchedX->h) / static_cast<double>(bestWl->h);
            int nx = matchedX->x + static_cast<int>(std::lround((r.left() - bestWl->x) * sx));
            int ny = matchedX->y + static_cast<int>(std::lround((r.top() - bestWl->y) * sy));
            int nw = std::max(0, static_cast<int>(std::lround(r.width() * sx)));
            int nh = std::max(0, static_cast<int>(std::lround(r.height() * sy)));
            Rect out;
            out.setPosition(nx, ny).setSize(nw, nh);
            return out;
        }

        // Fallback if output names do not match (e.g. XWAYLAND0 vs DP-1):
        // derive uniform scale from total bounding box width, with symmetric X & Y origin translation.
        int wlMinX = std::numeric_limits<int>::max(), wlMaxX = std::numeric_limits<int>::min();
        int wlMinY = std::numeric_limits<int>::max();
        int xMinX = std::numeric_limits<int>::max(), xMaxX = std::numeric_limits<int>::min();
        int xMinY = std::numeric_limits<int>::max();
        for (const auto &[id, entry] : wlOutputs_) {
            if (entry->hasPos && entry->hasSize && entry->w > 0 && entry->h > 0) {
                wlMinX = std::min(wlMinX, entry->x);
                wlMaxX = std::max(wlMaxX, entry->x + entry->w);
                wlMinY = std::min(wlMinY, entry->y);
            }
        }
        for (const auto &xo : xOutputs_) {
            if (xo.w > 0 && xo.h > 0) {
                xMinX = std::min(xMinX, xo.x);
                xMaxX = std::max(xMaxX, xo.x + xo.w);
                xMinY = std::min(xMinY, xo.y);
            }
        }
        if (wlMaxX > wlMinX && xMaxX > xMinX) {
            double s = static_cast<double>(xMaxX - xMinX) /
                       static_cast<double>(wlMaxX - wlMinX);
            if (std::abs(s - 1.0) > 0.01) {
                int nx = xMinX + static_cast<int>(std::lround((r.left() - wlMinX) * s));
                int ny = xMinY + static_cast<int>(std::lround((r.top() - wlMinY) * s));
                int nw = std::max(0, static_cast<int>(std::lround(r.width() * s)));
                int nh = std::max(0, static_cast<int>(std::lround(r.height() * s)));
                Rect out;
                out.setPosition(nx, ny).setSize(nw, nh);
                return out;
            }
        }
        return std::nullopt;
    }

    void onCursorRectChanged(CursorRectChangedEvent &event) {
        if (adjusting_) {
            return;
        }
        auto *ic = event.inputContext();
        if (!ic) {
            return;
        }
        if (ic->frontendName() != "ibus") {
            return;
        }
        if (ic->display().rfind("wayland:", 0) != 0) {
            return;
        }
        if (instance_->currentUI() != "classicui") {
            return;
        }

        const Rect orig = ic->cursorRect();
        auto mapped = mapWaylandLogicalToXWayland(orig);
        if (!mapped || *mapped == orig) {
            return;
        }

        adjusting_ = true;
        ic->setCursorRect(*mapped);
        adjusting_ = false;
    }

    void stripClientSideInputPanel(InputContext *ic) {
        if (adjustingCap_ || !ic) {
            return;
        }
        if (ic->program() != "wechat") {
            return;
        }
        auto flags = ic->capabilityFlags();
        if (flags.test(CapabilityFlag::ClientSideInputPanel)) {
            adjustingCap_ = true;
            ic->setCapabilityFlags(
                flags.unset(CapabilityFlag::ClientSideInputPanel));
            adjustingCap_ = false;
            FCITX_INFO() << "ibusxwaylandscale: stripped ClientSideInputPanel "
                            "for program=" << ic->program();
        }
    }

    bool adjusting_ = false;
    bool adjustingCap_ = false;

    std::unique_ptr<HandlerTableEntry<EventHandler>> cursorWatcher_;
    std::unique_ptr<HandlerTableEntry<EventHandler>> capWatcher_;
    std::unique_ptr<HandlerTableEntry<EventHandler>> icCreatedWatcher_;
    std::unique_ptr<HandlerTableEntry<WaylandConnectionCreated>> wlCreated_;
    std::unique_ptr<HandlerTableEntry<WaylandConnectionClosed>> wlClosed_;
    std::unique_ptr<HandlerTableEntry<XCBConnectionCreated>> xcbCreated_;
    std::unique_ptr<HandlerTableEntry<XCBConnectionClosed>> xcbClosed_;
    std::unique_ptr<HandlerTableEntry<XCBEventFilter>> xcbFilter_;

    std::string wlName_;
    wl_display *wlDisplay_ = nullptr;
    wl_registry *wlRegistry_ = nullptr;
    zxdg_output_manager_v1 *xdgOutputMgr_ = nullptr;
    std::unordered_map<uint32_t, std::unique_ptr<WaylandOutputEntry>> wlOutputs_;

    std::string xcbName_;
    xcb_connection_t *xcbConn_ = nullptr;
    xcb_window_t xcbRoot_ = XCB_NONE;
    uint8_t randrFirstEvent_ = 0;
    std::vector<OutputRect> xOutputs_;
};

class IBusXWaylandScaleFactory final : public AddonFactory {
public:
    AddonInstance *create(AddonManager *manager) override {
        return new IBusXWaylandScale(manager->instance());
    }
};

} // namespace fcitx

#ifdef FCITX_ADDON_FACTORY_V2_BACKWARDS
FCITX_ADDON_FACTORY_V2_BACKWARDS(ibusxwaylandscale,
                                 fcitx::IBusXWaylandScaleFactory);
#else
FCITX_ADDON_FACTORY(fcitx::IBusXWaylandScaleFactory);
#endif
