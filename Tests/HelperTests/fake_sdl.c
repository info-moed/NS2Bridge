// A fake SDL for the helper's end-to-end test: just enough of SDL's virtual-joystick API to record what the
// helper does. Built twice: -DFAKE_SDL3 as libSDL3.0.dylib, otherwise as libSDL2-2.0.0.dylib (the names matter:
// the helper finds SDL3 among the loaded images by name).
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

typedef struct { int32_t type; float rate; } sensor_desc;
typedef struct {
    int attached, detached, opened, closed;
    uint16_t product, nsensors, nbuttons, naxes;
    int16_t axes[8];
    uint32_t buttons;
    float accel[3], gyro[3];
    int sensor_events;
    int present, open;                  // virtual gamepads SDL has now; the helper's handle is open
    void *userdata;
    void (*update)(void *);
    void *rumble;                       // bool(*)(void*,u16,u16) on SDL3, int(*)(…) on SDL2
} fake_state_t;

static fake_state_t state;
fake_state_t *fake_state(void) { return &state; }
static int joystick;                    // the one virtual joystick's handle (address used as SDL_Joystick*)

uint32_t SDL_WasInit(uint32_t flags) { return flags & 0x200; }

int SDL_PollEvent(void *event) {        // SDL updates joysticks while pumping events; who asks for one gets a stick event
    if (state.present && state.update) state.update(state.userdata);
    if (event) memcpy(event, (uint32_t[]){0x650}, 4);
    return event != NULL;
}
static void attached(void) { state.attached++; state.present++; }
static void detached(void) { if (state.present) { state.present--; state.detached++; } }

#ifdef FAKE_SDL3
typedef struct {
    uint32_t version;
    uint16_t type, padding, vendor_id, product_id, naxes, nbuttons, nballs, nhats, ntouchpads, nsensors, padding2[2];
    uint32_t button_mask, axis_mask;
    const char *name;
    const void *touchpads;
    const sensor_desc *sensors;
    void *userdata;
    void (*Update)(void *);
    void (*SetPlayerIndex)(void *, int);
    bool (*Rumble)(void *, uint16_t, uint16_t);
} desc3;

uint32_t SDL_AttachVirtualJoystick(const desc3 *d) {
    attached();
    state.product = d->product_id; state.nsensors = d->nsensors; state.nbuttons = d->nbuttons; state.naxes = d->naxes;
    state.userdata = d->userdata; state.update = d->Update; state.rumble = (void *)d->Rumble;
    return 42;
}
bool SDL_DetachVirtualJoystick(uint32_t id) { (void)id; detached(); return true; }
void *SDL_OpenJoystick(uint32_t id) { (void)id; state.opened++; state.open = 1; return &joystick; }
void SDL_CloseJoystick(void *j) { (void)j; state.closed++; state.open = 0; }
void *SDL_GetJoystickFromID(uint32_t id) { (void)id; return state.open ? &joystick : NULL; }
void *SDL_GetGamepadFromID(uint32_t id) { (void)id; return &state; }
bool SDL_SetJoystickVirtualAxis(void *j, int axis, int16_t v) { (void)j; if (axis < 8) state.axes[axis] = v; return true; }
bool SDL_SetJoystickVirtualButton(void *j, int b, bool down) {
    (void)j;
    if (down) state.buttons |= 1u << b; else state.buttons &= ~(1u << b);
    return true;
}
bool SDL_SendJoystickVirtualSensorData(void *j, int32_t type, uint64_t ts, const float *data, int n) {
    (void)j; (void)ts;
    if (n == 3) memcpy(type == 1 ? state.accel : state.gyro, data, sizeof(float) * 3);
    state.sensor_events++;
    return true;
}
void fake_rumble(uint16_t lo, uint16_t hi) { ((bool (*)(void *, uint16_t, uint16_t))state.rumble)(state.userdata, lo, hi); }
#else
typedef struct {
    uint16_t version, type, naxes, nbuttons, nhats, vendor_id, product_id, padding;
    uint32_t button_mask, axis_mask;
    const char *name;
    void *userdata;
    void (*Update)(void *);
    void (*SetPlayerIndex)(void *, int);
    int (*Rumble)(void *, uint16_t, uint16_t);
} desc2;

int SDL_JoystickAttachVirtualEx(const desc2 *d) {
    attached();
    state.product = d->product_id; state.nbuttons = d->nbuttons; state.naxes = d->naxes;
    state.userdata = d->userdata; state.update = d->Update; state.rumble = (void *)d->Rumble;
    return 0;                           // device index
}
int SDL_NumJoysticks(void) { return state.present; }
int32_t SDL_JoystickGetDeviceInstanceID(int i) { (void)i; return 7; }
int SDL_JoystickDetachVirtual(int i) { (void)i; detached(); return 0; }
void *SDL_JoystickOpen(int i) { (void)i; state.opened++; state.open = 1; return &joystick; }
void SDL_JoystickClose(void *j) { (void)j; state.closed++; state.open = 0; }
void *SDL_JoystickFromInstanceID(int32_t id) { (void)id; return state.open ? &joystick : NULL; }
void *SDL_GameControllerFromInstanceID(int32_t id) { (void)id; return &state; }
int32_t SDL_JoystickInstanceID(void *j) { (void)j; return 7; }
int SDL_JoystickSetVirtualAxis(void *j, int axis, int16_t v) { (void)j; if (axis < 8) state.axes[axis] = v; return 0; }
int SDL_JoystickSetVirtualButton(void *j, int b, uint8_t v) {
    (void)j;
    if (v) state.buttons |= 1u << b; else state.buttons &= ~(1u << b);
    return 0;
}
void fake_rumble(uint16_t lo, uint16_t hi) { ((int (*)(void *, uint16_t, uint16_t))state.rumble)(state.userdata, lo, hi); }
#endif

// A USB Switch 2 Pro as SDL's generic Mac driver shows it, for the calls the helper takes over. Any handle is this pad.
#ifdef FAKE_SDL3
#define SDL(three, two) three
#else
#define SDL(three, two) two
#endif
typedef struct { uint8_t data[16]; } guid;
uint16_t SDL(SDL_GetGamepadVendor, SDL_GameControllerGetVendor)(void *p) { (void)p; return 0x057E; }
uint16_t SDL(SDL_GetGamepadProduct, SDL_GameControllerGetProduct)(void *p) { (void)p; return 0x2069; }
uint16_t SDL(SDL_GetJoystickVendor, SDL_JoystickGetVendor)(void *j) { (void)j; return 0x057E; }
uint16_t SDL(SDL_GetJoystickProduct, SDL_JoystickGetProduct)(void *j) { (void)j; return 0x2069; }
const char *SDL(SDL_GetGamepadPath, SDL_GameControllerPath)(void *p) { (void)p; return "DevSrvsID:77"; }
const char *SDL(SDL_GetJoystickPath, SDL_JoystickPath)(void *j) { (void)j; return "DevSrvsID:77"; }
void *SDL(SDL_GetGamepadJoystick, SDL_GameControllerGetJoystick)(void *p) { return p; }
guid SDL(SDL_GetJoystickGUID, SDL_JoystickGetGUID)(void *j) { (void)j; return (guid){{0}}; }
int16_t SDL(SDL_GetGamepadAxis, SDL_GameControllerGetAxis)(void *p, int axis) { (void)p; return axis ? -10100 : 10500; }
int SDL(SDL_RumbleGamepad, SDL_GameControllerRumble)(void *p, uint16_t lo, uint16_t hi, uint32_t ms) { (void)p; (void)lo; (void)hi; (void)ms; return 0; }
int SDL(SDL_RumbleJoystick, SDL_JoystickRumble)(void *j, uint16_t lo, uint16_t hi, uint32_t ms) { (void)j; (void)lo; (void)hi; (void)ms; return 0; }
