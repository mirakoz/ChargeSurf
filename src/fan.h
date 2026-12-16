#pragma once
#include <stdio.h>
#include <sys/types.h>

// What the app asks for. rpm 0 = automatic (macOS), FAN_MAX = full speed. The request holds until
// `until` (unix time, 0 = no end) and only while the app with process id `app` is running.
#define FAN_MAX 99999
typedef struct { int rpm; long until; pid_t app; } FanRequest;

void fan_init(const char *dir, const char *self, FanRequest (*request)(void), void (*log)(const char *, ...));
void fan_changed(void);      // the request may have changed
void fan_sleep(void);        // gives the fan back before the Mac sleeps; returns when that is done
void fan_wake(void);
void fan_shutdown(void);     // gives the fan back for good; returns when that is done
int  fan_guard(const char *dir);      // the guard process (see fan.c)
int  fan_release_left(const char *dir);   // gives back a fan that ChargeSurf left in manual mode

// The lowest speed allowed at a chip temperature: none up to 70 C, then rising to full speed at 95 C.
double fan_floor(double chip, double min, double max);
