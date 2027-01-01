// The force-feedback plug-in (Hooks/NS2FF), compiled in and called as macOS's ForceFeedback framework calls it: a
// timed effect must carry its length, an endless one none, a stop must stop. Run by scripts/helper-test.sh.
#include "../../Hooks/NS2FF/NS2FF.c"
#include <stdio.h>

static int sock;
/// Length in ms of the last packet that arrived, -1 = none, -2 = a stop.
static long last_length(void) {
    uint8_t p[64]; long ms = -1;
    while (recv(sock, p, sizeof p, 0) >= 23) { uint32_t d; memcpy(&d, p + 8, 4); ms = p[4] || p[5] ? (long)d : -2; }
    return ms;
}

int main(void) {
    sock = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in at = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t n = sizeof at;
    bind(sock, (struct sockaddr *)&at, n);
    getsockname(sock, (struct sockaddr *)&at, &n);
    struct timeval wait = {.tv_usec = 100000};
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait);
    NS2FF *me = NS2FFFactory(NULL, NS2_FF_TYPE_ID);
    me->dest = at;                                                // to this test, not to NS2 Bridge

    void *ff = &me->ffVtbl;
    FFPERIODIC sine = {.dwMagnitude = 5000};
    FFEFFECT e = {.dwSize = sizeof e, .dwDuration = 200000, .dwGain = 10000, .cbTypeSpecificParams = sizeof sine, .lpvTypeSpecificParams = &sine};
    FFEffectDownloadID id = 0;
    me->ffVtbl->DownloadEffect(ff, kFFEffectType_Sine_ID, &id, &e, FFEP_ALLPARAMS);
    me->ffVtbl->StartEffect(ff, id, 0, 1);
    long timed = last_length();
    me->ffVtbl->DownloadEffect(ff, kFFEffectType_Sine_ID, &id, &e, FFEP_ALLPARAMS | FFEP_START);     // Apple: one time
    long flagged = last_length();
    me->ffVtbl->StartEffect(ff, id, 0, 0);
    long none = last_length();
    usleep(150000);                                                // it is over now
    FFEffectStatusFlag status = FFEGES_PLAYING;
    me->ffVtbl->GetEffectStatus(ff, id, &status);
    me->ffVtbl->DownloadEffect(ff, kFFEffectType_Sine_ID, &id, &e, FFEP_TYPESPECIFICPARAMS);
    long over = last_length();
    e.dwDuration = FF_INFINITE;
    me->ffVtbl->DownloadEffect(ff, kFFEffectType_Sine_ID, &id, &e, FFEP_ALLPARAMS);
    me->ffVtbl->StartEffect(ff, id, 0, 1);
    long endless = last_length();
    me->ffVtbl->StopEffect(ff, id);
    long stopped = last_length();
    int ok = timed == 200 && flagged == 200 && none == 200 && !status && over == -1 && endless == 0 && stopped == -2;
    printf("%s: force-feedback plug-in (200 ms effect: %ld, by flag: %ld, 0 times: %ld, playing after it: %d, new strength then: %ld, endless: %ld, stop: %ld)\n",
           ok ? "PASS" : "FAIL", timed, flagged, none, (int)status, over, endless, stopped);
    return !ok;
}
