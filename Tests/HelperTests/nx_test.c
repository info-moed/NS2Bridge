// End-to-end test of the game helper's Switch-game mode (Hooks/ns2rumble.c, "Switch games"), no game or controller
// needed. This program stands in for nxnative's engine: it exports the engine's front-end functions the helper looks
// up (dm_pad_set_player, dm_pad_players, dm_motion_set_hid, dm_haptics_apple_set_sink, ...) and records what the
// helper does with them, while it plays NS2 Bridge's side of the loopback protocol. Run by scripts/helper-test.sh.
//
//   nx_test <path to ns2rumble.dylib>
#include <arpa/inet.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { printf("FAIL: " __VA_ARGS__); printf("\n"); failures++; } } while (0)

// ---- the fake engine (names and signatures as nxnative's dm_input.h / haptics_apple.h)

typedef struct { float amplitude_low, frequency_low, amplitude_high, frequency_high; } dm_vibration;
typedef struct { int player; uint64_t epoch; dm_vibration motor[2]; } dm_haptic_state;

static volatile int pad_calls, last_player = -1, motion_calls, motion_player = -1;
static volatile uint64_t last_buttons, motion_t, samples;
static volatile int32_t last_axes[4];
static volatile uint32_t players_mask = 0xFFFFFFFF;
static float motion_acc[3], motion_rot[3];
static void (*volatile sinks[8])(const dm_haptic_state *);

__attribute__((visibility("default"))) void dm_pad_set_player(int p, uint64_t b, int32_t lx, int32_t ly, int32_t rx, int32_t ry) {
    if (!b && !lx && !ly && !rx && !ry && p == last_player && pad_calls > 0) { last_buttons = 0; return; }   // a release
    last_player = p; last_buttons = b; last_axes[0] = lx; last_axes[1] = ly; last_axes[2] = rx; last_axes[3] = ry;
    pad_calls++;
}
__attribute__((visibility("default"))) void dm_pad_players(uint32_t mask) { players_mask = mask; }
__attribute__((visibility("default"))) void dm_motion_set_hid(int p, const float acc[3], const float rot[3], uint64_t t) {
    motion_player = p; memcpy(motion_acc, acc, sizeof motion_acc); memcpy(motion_rot, rot, sizeof motion_rot); motion_t = t;
    motion_calls++;
}
__attribute__((visibility("default"))) void dm_motion_clear_hid(int p) { (void)p; }
__attribute__((visibility("default"))) uint64_t dm_input_samples(void) { return samples; }
__attribute__((visibility("default"))) void dm_haptics_apple_set_sink(int p, void (*sink)(const dm_haptic_state *)) {
    if (p >= 0 && p < 8) sinks[p] = sink;
}

// ---- NS2 Bridge's side

static int sock;
static struct sockaddr_in helper;

static ssize_t receive(const char *magic, uint8_t *buf, size_t len, int tries) {
    for (int i = 0; i < tries; i++) {
        socklen_t sl = sizeof helper;
        ssize_t n = recvfrom(sock, buf, len, 0, (struct sockaddr *)&helper, &sl);
        if (n >= 4 && memcmp(buf, magic, 4) == 0) return n;
    }
    return 0;
}

/// One "NS2N" entry (SwitchPad.swift): player 2, A + ZR + d-pad up, sticks, motion at 123456789 ns.
static void send_pad(void) {
    uint8_t p[6 + 48] = {'N', 'S', '2', 'N', 1, 1};
    uint8_t *e = p + 6;
    uint16_t product = 0x2069;
    uint32_t buttons = 1u << 0 | 1u << 9 | 1u << 13;
    int16_t sticks[4] = {1000, -2000, 32767, -32767};
    float acc[3] = {0, 0, -1}, rot[3] = {0.5f, -0.25f, 1};
    uint64_t t = 123456789;
    e[0] = 2; e[1] = 1;
    memcpy(e + 2, &product, 2); memcpy(e + 4, &buttons, 4); memcpy(e + 8, sticks, 8);
    memcpy(e + 16, acc, 12); memcpy(e + 28, rot, 12); memcpy(e + 40, &t, 8);
    sendto(sock, p, sizeof p, 0, (struct sockaddr *)&helper, sizeof helper);
}

int main(int argc, char **argv) {
    if (argc < 2) { printf("usage: nx_test <ns2rumble.dylib>\n"); return 2; }
    sock = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in me = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    bind(sock, (struct sockaddr *)&me, sizeof me);
    socklen_t ml = sizeof me;
    getsockname(sock, (struct sockaddr *)&me, &ml);
    struct timeval tv = {.tv_sec = 0, .tv_usec = 100000};
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    char port[8];
    snprintf(port, sizeof port, "%u", ntohs(me.sin_port));
    setenv("NS2_BRIDGE_PORT", port, 1);

    if (!dlopen(argv[1], RTLD_NOW)) { printf("FAIL: dlopen: %s\n", dlerror()); return 1; }
    uint8_t buf[256];
    ssize_t n = receive("NS2K", buf, sizeof buf, 50);
    CHECK(n >= 9 && (buf[8] & 1), "keep-alive without the Switch-game flag (%zd bytes)", n);

    send_pad();
    for (int i = 0; i < 50 && (!pad_calls || !motion_calls); i++) usleep(10000);
    CHECK(pad_calls > 0 && last_player == 1, "pad not set for player 2 (calls %d, player %d)", pad_calls, last_player);
    CHECK(last_buttons == (1u << 0 | 1u << 9 | 1u << 13), "buttons 0x%llx", (unsigned long long)last_buttons);
    CHECK(last_axes[0] == 1000 && last_axes[1] == -2000 && last_axes[2] == 32767 && last_axes[3] == -32767,
          "sticks %d %d %d %d", last_axes[0], last_axes[1], last_axes[2], last_axes[3]);
    CHECK(motion_calls > 0 && motion_player == 1 && motion_t == 123456789, "motion player %d t %llu", motion_player,
          (unsigned long long)motion_t);
    CHECK(motion_acc[2] == -1 && motion_rot[0] == 0.5f && motion_rot[1] == -0.25f && motion_rot[2] == 1, "motion values");

    for (int i = 0; i < 30 && players_mask != 2; i++) { send_pad(); usleep(20000); }
    CHECK(players_mask == 2, "player mask 0x%x, want 0x2", players_mask);
    CHECK(sinks[1] == NULL, "vibration sink set before the game reads input");

    samples = 1;                                                  // the game reads input: the engine is up
    for (int i = 0; i < 30 && !sinks[1]; i++) { send_pad(); usleep(20000); }
    CHECK(sinks[1] != NULL, "no vibration sink for player 2");
    CHECK(sinks[0] == NULL, "a vibration sink for a player the helper doesn't feed");
    if (sinks[1]) {
        dm_haptic_state st = {.player = 1, .motor = {{0.5f, 160, 0.25f, 320}, {0.75f, 100, 1, 640}}};
        sinks[1](&st);
        n = receive("NS2Q", buf, sizeof buf, 20);
        float v[8] = {0};
        if (n >= 40) memcpy(v, buf + 8, sizeof v);
        CHECK(n >= 40 && buf[4] == 1 && buf[5] == 2, "vibration packet (%zd bytes, player %d)", n, n >= 6 ? buf[5] : -1);
        CHECK(v[0] == 0.5f && v[1] == 160 && v[2] == 0.25f && v[3] == 320 && v[4] == 0.75f && v[5] == 100 && v[6] == 1 && v[7] == 640,
              "vibration values");
    }

    // Updates stop: within about a second the player is released and its sink removed.
    for (int i = 0; i < 30 && (players_mask != 0 || sinks[1]); i++) usleep(100000);
    CHECK(players_mask == 0, "player still in the mask after updates stopped (0x%x)", players_mask);
    CHECK(sinks[1] == NULL, "vibration sink kept after updates stopped");
    CHECK(last_buttons == 0, "buttons still held after updates stopped");

    printf(failures ? "FAIL: helper Switch-game mode (%d)\n" : "PASS: helper Switch-game mode\n", failures);
    return failures ? 1 : 0;
}
