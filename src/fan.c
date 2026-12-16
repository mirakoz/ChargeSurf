// Fan control, on request. macOS controls the fans unless the app asks for a speed; then this
// sets the fans to manual mode (F<n>md = 1) and writes the target (F<n>Tg), and gives them back
// (F<n>md = 0) as soon as the request ends.
//
// Safety:
//  - Only on Macs where the mode key alone is enough: F<n>md and no Ftst. Others need an unlock
//    step that ChargeSurf doesn't do; there the fans are only watched.
//  - In manual mode macOS no longer raises the speed by itself, and what it would want can't be
//    read. So there is a floor that rises with the chip's temperature (fan_floor), and a fan that
//    macOS was already running is not slowed down until the chip has cooled.
//  - The fans go back to macOS when the request runs out, when the app is gone, before sleep,
//    when the daemon stops, when the sensors can't be read and when the fan doesn't follow.
//    If that fails, the daemon and the guard go on trying.
//  - A guard process gets a sign of life with every step. If the daemon dies or hangs, the guard
//    gives the fans back. A marker file does the same at the next start.
//  - A fan that another app controls is left alone.
#include "fan.h"
#include "smc.h"
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef STEP_MS
#define STEP_MS 2000
#endif
#define GUARD_TIMEOUT_MS (STEP_MS * 10)
#define MAX_FANS 4
#define MAX_SENSORS 256
extern char **environ;

static dispatch_queue_t gQueue;          // everything below runs here, except in the guard process
static dispatch_source_t gTimer;
static FanRequest (*gRequest)(void);
static void (*gLog)(const char *, ...);
static char gDir[512], gSelf[1024];
static int gFans = -1, gSupported = 0;   // fans: -1 until known
static double gMin[MAX_FANS], gMax[MAX_FANS], gStart[MAX_FANS];   // gStart: macOS's target when we took over
static char gSensor[MAX_SENSORS][5]; static int gSensors = -1;
static int gManual = 0, gAsleep = 0, gStopped = 0, gBlocked = 0;   // gBlocked: gave up until the next request
static int gRetaken = 0, gLazy = 0, gSteps = 0;
static double gFloor = 0, gAsked[MAX_FANS];          // gAsked: the speed written in the last step
static int gStuck = 0;                   // the fans could not be given back yet
static int gGuardPipe = -1; static pid_t gGuard = 0;

double fan_floor(double chip, double min, double max) {
    if (chip <= 70) return 0;
    if (chip >= 95) return max;
    return min + (max - min) * (chip - 70) / 25;
}

// ---- SMC ----

static void nap(int ms) { struct timespec t = { ms / 1000, (ms % 1000) * 1000000L }; nanosleep(&t, NULL); }
static double number(const char *k) { float f; return smc_float(k, &f) || !isfinite(f) ? NAN : f; }
static void key(char *out, int fan, const char *what) { snprintf(out, 5, "F%d%s", fan, what); }

static int fan_count(void) {         // -1: not known
    SMCVal v; int r = smc_read("FNum", &v);
    return r == SMC_NO_KEY ? 0 : r || v.size != 1 ? -1 : v.bytes[0] > MAX_FANS ? MAX_FANS : v.bytes[0];
}
static int mode_of(int i) { char k[5]; SMCVal v; key(k, i, "md"); return smc_read(k, &v) || v.size != 1 ? -1 : v.bytes[0]; }
static int set_mode(int i, uint8_t m) { char k[5]; key(k, i, "md"); return smc_write(k, &m, 1); }
static int set_speed(int i, double rpm) { char k[5]; float f = (float)rpm; uint8_t b[4]; memcpy(b, &f, 4); key(k, i, "Tg"); return smc_write(k, b, 4); }
static double read_fan(int i, const char *what) { char k[5]; key(k, i, what); return number(k); }

// Every fan back to macOS, checked by reading. 0 = done.
static int release_all(int fans) {
    int left = 0;
    for (int i = 0; i < fans; i++) {
        int n = 0;
        while (mode_of(i) != 0 && n++ < 50) { set_mode(i, 0); if (mode_of(i) == 0) break; nap(100); }
        if (mode_of(i) != 0) left++;
    }
    return left;
}

static double chip_temperature(void) {
    if (gSensors < 0) {
        gSensors = 0;
        uint32_t n = smc_key_count(); char k[5];
        for (uint32_t i = 0; i < n && gSensors < MAX_SENSORS; i++)
            if (!smc_key_at(i, k) && k[0] == 'T' && k[1] && strchr("pegf", k[1]) && strncmp(k, "TfC", 3) && !isnan(number(k))) memcpy(gSensor[gSensors++], k, 5);
    }
    double top = NAN;
    for (int i = 0; i < gSensors; i++) { double t = number(gSensor[i]); if (t > 1 && t < 130 && !(t <= top)) top = t; }
    return top;
}

static void learn(void) {
    if (gFans >= 0) return;
    int n = fan_count(); if (n < 0) return;
    SMCVal v;
    gSupported = n > 0 && smc_read("Ftst", &v) == SMC_NO_KEY;      // any other error: not known, so no
    for (int i = 0; i < n; i++) {
        gMin[i] = read_fan(i, "Mn"); gMax[i] = read_fan(i, "Mx");
        if (mode_of(i) < 0 || !(gMin[i] > 300 && gMax[i] > gMin[i] && gMax[i] < 15000)) gSupported = 0;
    }
    gFans = n;
}

// ---- Files: a marker while the fans are ours, and the state for the app ----

static void path(char *out, size_t n, const char *dir, const char *name) { snprintf(out, n, "%s/%s", dir, name); }

static void report(const char *state) {
    static char last[16] = "";
    if (!strcmp(last, state)) return;
    strlcpy(last, state, sizeof last);
    char p[600], t[610]; path(p, sizeof p, gDir, "fan-status"); snprintf(t, sizeof t, "%s.tmp", p);
    FILE *f = fopen(t, "w"); if (!f) return;
    fprintf(f, "state=%s\n", state); fclose(f); chmod(t, 0644); rename(t, p);
}

static int marked(const char *dir) { char p[600]; path(p, sizeof p, dir, "fan-manual"); return !access(p, F_OK); }

static int release_and_unmark(const char *dir) {
    int n = fan_count();
    if (n < 0 || release_all(n)) return -1;
    char p[600]; path(p, sizeof p, dir, "fan-manual"); unlink(p);
    return 1;
}
int fan_release_left(const char *dir) { return marked(dir) ? release_and_unmark(dir) : 0; }

// ---- Guard: `chargesurfd fan-guard`, reads signs of life from stdin ----

int fan_guard(const char *dir) {
    int s[] = { SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGTSTP };
    for (int i = 0; i < 5; i++) signal(s[i], SIG_IGN);
    for (;;) {
        struct pollfd p = { STDIN_FILENO, POLLIN, 0 };
        int r = poll(&p, 1, GUARD_TIMEOUT_MS);
        if (r < 0 && errno == EINTR) continue;
        char b[16]; ssize_t n = r > 0 ? read(STDIN_FILENO, b, sizeof b) : 0;
        if (n > 0 && memchr(b, 'q', (size_t)n)) return 0;       // given back by the daemon
        if (n > 0) continue;
        // With or without the marker: this process only lives while the fans are ours. And for as
        // long as it takes: nobody else may be there to do it.
        while (release_and_unmark(dir) < 0) { nap(1000); if (fan_count() < 0) { smc_close(); smc_open(); } }
        return 0;
    }
}

static int guard_start(void) {
    int fd[2]; if (pipe(fd)) return -1;
    fcntl(fd[1], F_SETFD, FD_CLOEXEC); fcntl(fd[1], F_SETFL, O_NONBLOCK);
    posix_spawn_file_actions_t a; posix_spawn_file_actions_init(&a);
    posix_spawn_file_actions_adddup2(&a, fd[0], STDIN_FILENO);
    posix_spawn_file_actions_addopen(&a, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&a, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawnattr_t t; posix_spawnattr_init(&t);
    posix_spawnattr_setflags(&t, POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT);
    char *argv[] = { gSelf, "fan-guard", NULL };
    int r = posix_spawn(&gGuard, gSelf, &a, &t, argv, environ);
    posix_spawn_file_actions_destroy(&a); posix_spawnattr_destroy(&t); close(fd[0]);
    if (r) { close(fd[1]); gGuard = 0; return -1; }
    gGuardPipe = fd[1];
    return 0;
}
static int guard_alive(void) { return gGuardPipe >= 0 && write(gGuardPipe, ".", 1) == 1; }
// Not released: the guard notices the closed pipe and goes on trying; guard_end() follows later.
static void guard_stop(int released) {
    if (gGuardPipe >= 0) { if (released) (void)!write(gGuardPipe, "q", 1); close(gGuardPipe); gGuardPipe = -1; }
    if (gGuard > 0 && released) { int st; waitpid(gGuard, &st, 0); gGuard = 0; }
}
static void guard_end(void) { if (gGuard > 0) { int st; kill(gGuard, SIGKILL); waitpid(gGuard, &st, 0); gGuard = 0; } }

// ---- Control ----

static void step(void);
static void timer_start(void) {
    if (gTimer) return;
    gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
    dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, STEP_MS * NSEC_PER_MSEC), STEP_MS * NSEC_PER_MSEC, NSEC_PER_MSEC * 100);
    dispatch_source_set_event_handler(gTimer, ^{ step(); });
    dispatch_resume(gTimer);
}
static void timer_stop(void) { if (gTimer) { dispatch_source_cancel(gTimer); dispatch_release(gTimer); gTimer = NULL; } }

static void give_back(const char *why, const char *state) {
    timer_stop();
    if (gManual) {
        int left = release_all(gFans);
        if (!left) { char p[600]; path(p, sizeof p, gDir, "fan-manual"); unlink(p); }
        guard_stop(left == 0);              // if it didn't work, the guard goes on trying
        gManual = 0;
        if (left) { gStuck = 1; state = "failed"; if (!gStopped) timer_start(); }
        gLog(left ? "ERROR: could not give the fan back to macOS (%s)" : "fan: back to macOS (%s)", why);
    }
    report(gStuck ? "failed" : state);
}

static void give_up(const char *why, const char *state) { gBlocked = 1; give_back(why, state); }

static int app_runs(pid_t pid) {
    char p[PROC_PIDPATHINFO_MAXSIZE];
    return pid > 1 && proc_pidpath(pid, p, sizeof p) > 0 && strstr(p, "/ChargeSurf.app/") != NULL;
}

static int take(void) {
    char p[600]; path(p, sizeof p, gDir, "fan-manual");
    for (int i = 0; i < gFans; i++) if (mode_of(i) != 0) return 1;       // another app's
    FILE *f = fopen(p, "w"); if (!f) return -1;
    fclose(f);
    if (guard_start()) { unlink(p); return -1; }
    gManual = 1; gRetaken = gLazy = gSteps = 0; gFloor = 0;
    for (int i = 0; i < gFans; i++) {
        gAsked[i] = 0;
        double t = read_fan(i, "Tg"), a = read_fan(i, "Ac");
        gStart[i] = fmax(isnan(t) ? 0 : t, isnan(a) ? 0 : a);
        if (set_mode(i, 1) || mode_of(i) != 1) return -1;
    }
    return 0;
}

static void step(void) {
    if (gStopped || gAsleep) return;
    if (gStuck) {                   // first things first
        if (fan_release_left(gDir) < 0) { timer_start(); return; }
        gStuck = 0; guard_end(); timer_stop(); report("auto");
        gLog("fan: back to macOS (after trying again)");
    }
    FanRequest r = gRequest();
    if (r.rpm <= 0 && gManual) { nap(50); r = gRequest(); }      // the app may be writing the file just now
    if (r.rpm <= 0) { give_back("automatic", "auto"); return; }
    if (r.until > 0 && time(NULL) >= r.until) { give_back("the time is up", "auto"); return; }
    if (!app_runs(r.app)) { give_back("the app is closed", "auto"); return; }
    if (gBlocked) return;
    learn();
    if (gFans <= 0 || !gSupported) { report("unsupported"); return; }
    double chip = chip_temperature();
    if (isnan(chip)) { give_up("no temperature reading", "failed"); return; }
    if (!gManual) {
        int t = take();
        if (t == 1) { gBlocked = 1; gLog("fan: another app controls it, left alone"); report("busy"); return; }
        if (t) { give_up("macOS did not accept manual mode", "failed"); return; }
        if (r.rpm >= FAN_MAX) gLog("fan: full speed on request (chip %.0f C)", chip);
        else gLog("fan: %d rpm on request (chip %.0f C)", r.rpm, chip);
    }
    if (!marked(gDir)) { give_up("given back from outside", "failed"); return; }        // chargesurfd reset
    if (!guard_alive()) { give_up("the guard process is gone", "failed"); return; }

    // The floor rises at once and falls slowly, so the fan doesn't go up and down.
    int raised = 0, slow = 0;
    double share = fan_floor(chip, 0, 1);
    gFloor = fmax(share, gFloor - 0.02);
    if (chip < 60) for (int i = 0; i < gFans; i++) gStart[i] = 0;
    for (int i = 0; i < gFans; i++) {
        double want = fmin(fmax(r.rpm, gMin[i]), gMax[i]), low = gFloor > 0 ? gMin[i] + (gMax[i] - gMin[i]) * gFloor : 0;
        double target = fmin(fmax(want, fmax(low, gStart[i])), gMax[i]);
        if (target > want + 50) raised = 1;
        if (mode_of(i) != 1) {
            if (++gRetaken > 3) { give_up("macOS took it back", "failed"); return; }
            set_mode(i, 1);
        }
        double now = read_fan(i, "Tg");
        // A new target can be read back a moment later, so what was written last time is checked.
        if (gAsked[i] > 0 && !(fabs(now - gAsked[i]) <= 10)) slow = 1;
        if (isnan(now) || fabs(now - target) > 10) { if (set_speed(i, target)) slow = 1; }
        gAsked[i] = target;
        double actual = read_fan(i, "Ac");
        if (!(actual > target * 0.8)) slow = 1;
    }
    // A fan needs a few seconds to start; after that it has to follow.
    gLazy = slow ? gLazy + 1 : 0;
    if (gLazy > 10) { give_up("the fan does not follow", "failed"); return; }
    if (++gSteps % 300 == 0) gRetaken = 0;
    report(raised ? "raised" : "manual");
    timer_start();
}

void fan_init(const char *dir, const char *self, FanRequest (*request)(void), void (*log)(const char *, ...)) {
    strlcpy(gDir, dir, sizeof gDir); strlcpy(gSelf, self, sizeof gSelf);
    gRequest = request; gLog = log;
    signal(SIGPIPE, SIG_IGN);
    gQueue = dispatch_queue_create("chargesurf.fan", DISPATCH_QUEUE_SERIAL);
    dispatch_sync(gQueue, ^{
        int r = fan_release_left(gDir);
        if (r > 0) gLog("fan: back to macOS (left in manual mode by an earlier run)");
        else if (r < 0) { gLog("ERROR: could not give the fan back to macOS after an earlier run"); gStuck = 1; timer_start(); }
        report(r < 0 ? "failed" : "auto");
        step();
    });
}
void fan_changed(void) { dispatch_async(gQueue, ^{ gBlocked = 0; step(); }); }
void fan_sleep(void) { if (gQueue) dispatch_sync(gQueue, ^{ gAsleep = 1; give_back("going to sleep", "auto"); }); }
void fan_wake(void) { if (gQueue) dispatch_async(gQueue, ^{ if (gAsleep) { gAsleep = 0; step(); } }); }
void fan_shutdown(void) { if (gQueue) dispatch_sync(gQueue, ^{ gStopped = 1; give_back("the service stops", "auto"); }); }
