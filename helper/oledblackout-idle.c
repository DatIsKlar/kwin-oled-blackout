// oledblackout-idle: tells the OLED Blackout KWin script when the user is away.
//
// It asks the compositor for one thing (ext_idle_notifier_v1, "input idle"):
// an event after N seconds without keyboard or mouse input, and an event when
// input returns. Those events carry no data: no keys, no cursor position, no
// window information. Playing videos do not hold the event back.
//
// Each event is passed on by triggering one of two KWin shortcuts that the
// script registers. Nothing is written to disk and events are not logged.
//
// Usage: oledblackout-idle SECONDS     (0 = feature off, exits right away)

#define _GNU_SOURCE // ppoll

#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <systemd/sd-bus.h>
#include <wayland-client.h>

#include "ext-idle-notify-v1-client-protocol.h"

#define EXIT_UNSUPPORTED 78 // the service does not restart on this code
#define MAX_SECONDS 86400

static struct wl_seat *seat;
static struct ext_idle_notifier_v1 *notifier;
static volatile sig_atomic_t stop;

static void on_signal(int sig)
{
    (void)sig;
    stop = 1;
}

// Triggers a shortcut of the KWin script. The connection is opened per message,
// so the helper does not listen on the session bus in between.
static int send_to_script(const char *shortcut)
{
    sd_bus *bus = NULL;
    int r = sd_bus_open_user(&bus);
    if (r >= 0) {
        sd_bus_set_method_call_timeout(bus, 3 * 1000000ULL);
        r = sd_bus_call_method(bus, "org.kde.kglobalaccel", "/component/kwin",
                               "org.kde.kglobalaccel.Component", "invokeShortcut",
                               NULL, NULL, "s", shortcut);
    }
    if (r < 0)
        fprintf(stderr, "could not reach KWin over D-Bus: %s\n", strerror(-r));
    sd_bus_flush_close_unref(bus);
    return r;
}

static void on_idled(void *data, struct ext_idle_notification_v1 *n)
{
    (void)data;
    (void)n;
    send_to_script("OLED Blackout: Away");
}

static void on_resumed(void *data, struct ext_idle_notification_v1 *n)
{
    (void)data;
    (void)n;
    send_to_script("OLED Blackout: Back");
}

static const struct ext_idle_notification_v1_listener idle_listener = {
    .idled = on_idled,
    .resumed = on_resumed,
};

static void on_global(void *data, struct wl_registry *registry, uint32_t name,
                      const char *interface, uint32_t version)
{
    (void)data;
    if (!seat && strcmp(interface, wl_seat_interface.name) == 0)
        seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
    else if (!notifier && version >= 2 && strcmp(interface, ext_idle_notifier_v1_interface.name) == 0)
        notifier = wl_registry_bind(registry, name, &ext_idle_notifier_v1_interface, 2);
}

static void on_global_remove(void *data, struct wl_registry *registry, uint32_t name)
{
    (void)data;
    (void)registry;
    (void)name;
}

static const struct wl_registry_listener registry_listener = {
    .global = on_global,
    .global_remove = on_global_remove,
};

int main(int argc, char **argv)
{
    char *end = NULL;
    errno = 0;
    long seconds = argc == 2 ? strtol(argv[1], &end, 10) : -1;
    if (argc != 2 || errno || end == argv[1] || *end || seconds < 0 || seconds > MAX_SECONDS) {
        fprintf(stderr, "usage: oledblackout-idle SECONDS (0 to %d)\n", MAX_SECONDS);
        return EXIT_UNSUPPORTED;
    }
    if (seconds == 0)
        return 0;

    // Block the signals except while waiting in ppoll, so none is missed.
    struct sigaction sa = {.sa_handler = on_signal};
    sigset_t blocked, normal;
    sigemptyset(&blocked);
    sigaddset(&blocked, SIGTERM);
    sigaddset(&blocked, SIGINT);
    sigprocmask(SIG_BLOCK, &blocked, &normal);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);

    struct wl_display *display = wl_display_connect(NULL);
    if (!display) {
        fprintf(stderr, "could not connect to the Wayland compositor\n");
        return 1;
    }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    if (wl_display_roundtrip(display) < 0)
        return 1;
    if (!seat || !notifier) {
        fprintf(stderr, "the compositor does not support ext_idle_notifier_v1 version 2\n");
        return EXIT_UNSUPPORTED;
    }

    // A previous run may have ended while the user was away.
    send_to_script("OLED Blackout: Back");

    struct ext_idle_notification_v1 *notification =
        ext_idle_notifier_v1_get_input_idle_notification(notifier, (uint32_t)seconds * 1000, seat);
    ext_idle_notification_v1_add_listener(notification, &idle_listener, NULL);

    int status = 0;
    struct pollfd fd = {.fd = wl_display_get_fd(display), .events = POLLIN};
    while (!stop) {
        if (wl_display_dispatch_pending(display) < 0 || (wl_display_flush(display) < 0 && errno != EAGAIN)) {
            status = 1;
            break;
        }
        if (ppoll(&fd, 1, NULL, &normal) < 0) {
            if (errno == EINTR)
                continue;
            status = 1;
            break;
        }
        if (wl_display_dispatch(display) < 0) {
            status = 1;
            break;
        }
    }

    // Never leave the script stuck in "away".
    if (status == 0)
        send_to_script("OLED Blackout: Back");
    wl_display_disconnect(display);
    return status;
}
