// End-to-end test of the game helper's virtual gamepads (Hooks/ns2rumble.c), no game or controller needed.
// Plays NS2 Bridge's side of the loopback protocol (docs/reference/helper-protocol.md) against the helper loaded
// into this process, with a fake SDL (fake_sdl.c) recording what the helper does. Run by scripts/helper-test.sh.
//
//   helper_test <path to ns2rumble.dylib>        built with -DFAKE_SDL3 or -DFAKE_SDL2
#include <arpa/inet.h>
#include <dlfcn.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

typedef struct {
    int attached, detached, opened, closed;
    uint16_t product, nsensors, nbuttons, naxes;
    int16_t axes[8];
    uint32_t buttons;
    float accel[3], gyro[3];
    int sensor_events;
    int present, open;
    void *userdata;
    void (*update)(void *);
    void *rumble;
} fake_state_t;
extern fake_state_t *fake_state(void);
extern void fake_rumble(uint16_t lo, uint16_t hi);
extern int SDL_PollEvent(void *event);          // from the fake SDL; the helper rewires this call to its wrapper
#ifdef FAKE_SDL3
#define SDL(three, two) three
#else
#define SDL(three, two) two
#endif
extern int SDL(SDL_RumbleGamepad, SDL_GameControllerRumble)(void *, uint16_t, uint16_t, uint32_t);
extern int SDL(SDL_RumbleJoystick, SDL_JoystickRumble)(void *, uint16_t, uint16_t, uint32_t);
extern int16_t SDL(SDL_GetGamepadAxis, SDL_GameControllerGetAxis)(void *, int);

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { printf("FAIL: " __VA_ARGS__); printf("\n"); failures++; } } while (0)

static int sock;
static struct sockaddr_in helper;

/// Next packet with this magic from the helper (remembers the helper's address), or 0 bytes on timeout.
static ssize_t receive(const char *magic, uint8_t *buf, size_t len) {
    for (int tries = 0; tries < 50; tries++) {
        socklen_t sl = sizeof helper;
        ssize_t n = recvfrom(sock, buf, len, 0, (struct sockaddr *)&helper, &sl);
        if (n >= 4 && memcmp(buf, magic, 4) == 0) return n;
    }
    return 0;
}

static void put(uint8_t *p, const void *v, size_t n) { memcpy(p, v, n); }

/// The next rumble packet must say exactly this.
static void expect_rumble(const char *what, uint16_t lo, uint16_t hi, uint32_t ms, uint64_t device) {
    uint8_t b[64] = {0}, want[22] = "NS2R";
    uint16_t product = 0x2069;
    put(want + 4, &lo, 2); put(want + 6, &hi, 2); put(want + 8, &ms, 4); put(want + 12, &product, 2); put(want + 14, &device, 8);
    CHECK(receive("NS2R", b, sizeof b) >= 23 && !memcmp(b, want, sizeof want), "%s: rumble not forwarded as asked", what);
}

static void send_state(void) {
    uint8_t p[6 + 52] = {'N', 'S', '2', 'V', 1, 1};
    uint8_t *e = p + 6;
    uint16_t product = 0x2069;
    uint32_t buttons = 1u << 0 | 1u << 11 | 1u << 17;            // south, d-pad up, GR
    int16_t axes[6] = {1000, -2000, 3000, -4000, -32768, 32767};
    float accel[3] = {0, 9.80665f, 1.8f}, gyro[3] = {0.1f, 0.2f, 0.3f};
    uint64_t us = 5000000;
    e[0] = 1; e[1] = 1;                                          // slot 1, motion valid
    put(e + 2, &product, 2); put(e + 4, &buttons, 4); put(e + 8, axes, 12);
    put(e + 20, accel, 12); put(e + 32, gyro, 12); put(e + 44, &us, 8);
    sendto(sock, p, sizeof p, 0, (struct sockaddr *)&helper, sizeof helper);
}

int main(int argc, char **argv) {
    if (argc < 2) { printf("usage: helper_test <ns2rumble.dylib>\n"); return 2; }
    sock = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in me = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    bind(sock, (struct sockaddr *)&me, sizeof me);
    socklen_t ml = sizeof me;
    getsockname(sock, (struct sockaddr *)&me, &ml);
    struct timeval tv = {.tv_sec = 0, .tv_usec = 100000};
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    char port[8];
    snprintf(port, sizeof port, "%u", ntohs(me.sin_port));
    setenv("NS2_BRIDGE_PORT", port, 1);                          // the helper talks to us, not to NS2 Bridge
    setenv("NS2_LAUNCHED", "1", 1);

    if (!dlopen(argv[1], RTLD_NOW)) { printf("FAIL: dlopen: %s\n", dlerror()); return 1; }
    uint8_t buf[256];
    CHECK(receive("NS2K", buf, sizeof buf) >= 8, "no keep-alive from the helper");
    fake_state_t *s = fake_state();

    // 1. A Bluetooth controller appears: the helper attaches a gamepad from the game's event call.
    send_state();
    usleep(100000);
    SDL_PollEvent(NULL);
    SDL_PollEvent(NULL);
    CHECK(s->attached == 1, "attached %d times, expected 1", s->attached);
    CHECK(s->product == 0x2069, "product %04X", s->product);
    CHECK(s->nbuttons == 18 && s->naxes == 6, "buttons %u axes %u", s->nbuttons, s->naxes);
    CHECK(s->axes[0] == 1000 && s->axes[1] == -2000 && s->axes[3] == -4000 && s->axes[4] == -32768 && s->axes[5] == 32767,
          "axes %d %d %d %d %d %d", s->axes[0], s->axes[1], s->axes[2], s->axes[3], s->axes[4], s->axes[5]);
    CHECK(s->buttons == (1u << 0 | 1u << 11 | 1u << 17), "buttons %04X", s->buttons);
#ifdef FAKE_SDL3
    CHECK(s->nsensors == 2, "sensors %u, expected 2 (SDL3 virtual sensors)", s->nsensors);
    CHECK(s->sensor_events >= 2 && fabsf(s->accel[1] - 9.80665f) < 1e-4f && fabsf(s->gyro[2] - 0.3f) < 1e-6f,
          "motion: %d events, accel y %.3f, gyro z %.3f", s->sensor_events, s->accel[1], s->gyro[2]);
#endif

    // 2. The game rumbles: the virtual gamepad (→ the Bluetooth controller), then a USB one through SDL's two calls.
    fake_rumble(0x4000, 0x8000);
    expect_rumble("virtual gamepad", 0x4000, 0x8000, 0, UINT64_MAX);
    int pad;
    SDL(SDL_RumbleGamepad, SDL_GameControllerRumble)(&pad, 0x1000, 0x2000, 250);
    expect_rumble("gamepad call", 0x1000, 0x2000, 250, 77);
    SDL(SDL_RumbleJoystick, SDL_JoystickRumble)(&pad, 0x3000, 0x5000, 400);
    expect_rumble("joystick call", 0x3000, 0x5000, 400, 77);

    // Sticks are rescaled with the calibration from the game's settings file (written by scripts/helper-test.sh).
    int x = SDL(SDL_GetGamepadAxis, SDL_GameControllerGetAxis)(&pad, 0), y = SDL(SDL_GetGamepadAxis, SDL_GameControllerGetAxis)(&pad, 1);
    CHECK(x == 16383 && y == -16384, "stick %d %d, want 16383 -16384 (settings file not read, or not rescaled)", x, y);
    uint8_t event[128] = {0};
    int16_t *value = (int16_t *)(event + SDL(24, 16));
    *value = 10500;
    SDL_PollEvent(event);
    CHECK(*value == 16383, "stick event %d, want 16383", *value);

    // The game restarts SDL, then closes every joystick it finds: each time one new gamepad, and no old one left over.
    for (int restart = 1; restart >= 0; restart--) {
        s->open = 0;
        if (restart) s->present = 0;
        send_state();
        usleep(100000);
        SDL_PollEvent(NULL);
        CHECK(s->present == 1 && s->open && s->attached == 3 - restart, "%s: %d gamepads, attached %d times", restart ? "SDL restarted" : "handle closed", s->present, s->attached);
    }

    // 3. Updates stop (controller off, out of range, NS2 Bridge quit): the gamepad is detached after a second.
    usleep(1300000);
    SDL_PollEvent(NULL);
    CHECK(!s->present && !s->open, "%d gamepads, handle open %d after updates stopped", s->present, s->open);

    printf("%s: helper virtual gamepad (%s)\n", failures ? "FAIL" : "PASS",
#ifdef FAKE_SDL3
           "SDL3"
#else
           "SDL2"
#endif
    );
    return failures ? 1 : 0;
}
