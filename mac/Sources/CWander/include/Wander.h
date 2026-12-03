#pragma once
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
typedef struct { double x, y, w, h; } WRect;
typedef struct { uint32_t id; WRect rect; bool targetable; } WWindow;
typedef enum { W_GRIP, W_ASCEND, W_CREST, W_ROOF, W_UNCREST, W_DESCEND, W_RELEASE, W_FINISHED } WPhase;
typedef struct {
    WRect screen;
    WPhase phase;
    double x,y,progress,gait;
    // Contact references belong to the window so a moved frame can carry its rider.
    double footLineY, noseAboveFeet, entryFootXOffset, entryProgress, footDrop, midOffset;
    int facing,side,heading;
    uint32_t anchor;
    bool detached;
} Wander;
// Positive: can cross. Negative: visible dead end. Zero: no outside-to-inside contact.
ptrdiff_t w_contact(WRect screen, const WWindow *windows, size_t count,
                 double beforeNose, double afterNose, double noseY, double footY);
void w_attach(Wander *s, WRect screen, WWindow window, int side, double footX, double footY,
              double midOffset, double footDrop, double entryProgress, double noseAboveFeet);
void w_tick(Wander *s,const WWindow *windows,size_t count,double dt);
