#include "Wander.h"
#include <math.h>
#include <string.h>

// AppKit points divided by the pet scale. The climb art animates around its
// registered corner; only the roof path and vertical section translate it.
static const double bodyRoom = 116, roofFoot = 23.333333, crestSeconds = 104. / 25.;
static double clamp(double x, double lo, double hi) { return fmax(lo, fmin(x, hi)); }
static bool intersects(WRect a, WRect b) {
    return a.x < b.x+b.w && a.x+a.w > b.x && a.y < b.y+b.h && a.y+a.h > b.y;
}
static double wallX(WRect r, int side) { return side == 1 ? r.x : r.x+r.w; }
// A crossing is only possible if the approach, the whole roof, and the far
// descent are visible. Pass underneath/alongside rejected windows on the desk.
static bool canRide(WRect screen, const WWindow *rows, size_t i, double footY, double noseY) {
    WRect r=rows[i].rect;
    double top=r.y+r.h;
    if (!rows[i].targetable || !rows[i].id || r.w<128 || r.h<50 || noseY<r.y || noseY>top ||
        top+bodyRoom+24>screen.y+screen.h || r.x-bodyRoom<screen.x || r.x+r.w+bodyRoom>screen.x+screen.w) return false;
    WRect left={r.x-bodyRoom, footY, bodyRoom+2, top-footY+12};
    WRect right={r.x+r.w-2, footY, bodyRoom+2, top-footY+12};
    WRect roof={r.x-51,top-5,r.w+102,bodyRoom};
    for (size_t j=0;j<i;j++) {
        if (intersects(left,rows[j].rect) || intersects(right,rows[j].rect) || intersects(roof,rows[j].rect)) return false;
    }
    return true;
}
ptrdiff_t w_contact(WRect screen,const WWindow *rows,size_t count,double before,double after,double noseY,double footY) {
    if (before==after) return 0;
    int side=after>before ? 1 : -1;
    double nearest=INFINITY; ptrdiff_t hit=0;
    for (size_t i=0;i<count;i++) {
        WRect r=rows[i].rect;
        double wall=wallX(r,side), gap=(wall-before)*side, travel=(after-before)*side;
        // A window that already surrounds the nose has a negative gap. Passing
        // its opposite edge from the inside is never a contact on this heading.
        if (gap<0 || gap>travel || gap>=nearest || noseY<r.y || noseY>r.y+r.h) continue;
        if (!rows[i].targetable || !rows[i].id) continue;
        bool exposed=true;
        for (size_t j=0;j<i;j++) {
            WRect front=rows[j].rect;
            if(wall>=front.x && wall<=front.x+front.w && noseY>=front.y && noseY<=front.y+front.h) {
                exposed=false; break;
            }
        }
        if(!exposed) continue;
        nearest=gap;
        hit=(ptrdiff_t)(i+1)*(canRide(screen,rows,i,footY,noseY)?1:-1);
    }
    return hit;
}
static void phase(Wander *s,WPhase next) { s->phase=next; s->progress=0; }
void w_attach(Wander *s,WRect screen,WWindow window,int side,double footX,double footY,
              double midOffset,double footDrop,double entryProgress,double noseAboveFeet) {
    memset(s,0,sizeof(*s));
    s->screen=screen; s->anchor=window.id; s->side=side; s->heading=side; s->facing=side;
    s->footLineY=footY; s->noseAboveFeet=noseAboveFeet; s->entryFootXOffset=footX-wallX(window.rect,side);
    s->midOffset=midOffset; s->footDrop=footDrop; s->entryProgress=entryProgress;
    s->x=footX-midOffset; s->y=footY+footDrop; phase(s,W_GRIP);
}
static bool advance(Wander *s,double span,double speed,double dt) {
    double old=s->progress; s->progress=fmin(1,s->progress+dt*speed/fmax(.001,span));
    s->gait+=fabs(s->progress-old)*span; return s->progress>=1;
}
void w_tick(Wander *s,const WWindow *rows,size_t count,double dt) {
    if (s->phase==W_FINISHED || !isfinite(dt) || dt<=0) return;
    dt=fmin(dt,.065);
    size_t i=0; while(i<count && rows[i].id!=s->anchor) i++;
    if (i==count || !canRide(s->screen,rows,i,s->footLineY,s->footLineY+s->noseAboveFeet)) {
        s->detached=true; phase(s,W_FINISHED); return;
    }
    WRect r=rows[i].rect;
    double foot=s->footLineY, wall=wallX(r,s->side), top=r.y+r.h;
    double start=fmin(foot+s->footDrop,top), distance=fmax(0,top-start), length=r.w-2*roofFoot;
    switch(s->phase) {
    case W_GRIP: case W_RELEASE: {
        bool entering=s->phase==W_GRIP, arrived=advance(s,.27,1,dt);
        double blend=entering ? s->progress : 1-s->progress;
        blend=blend*blend*(3-2*blend);
        double orientation=entering?1:-1;
        s->x=wall+orientation*(s->entryFootXOffset-s->midOffset)*(1-blend);
        s->y=(foot+s->footDrop)*(1-blend)+start*blend;
        if (arrived && entering) {
            if (distance>0.01 && s->entryProgress==0) phase(s,W_ASCEND);
            else { phase(s,W_CREST); s->progress=s->entryProgress; }
        } else if (arrived) {
            phase(s,W_FINISHED); s->facing=s->heading; s->x=wall-s->entryFootXOffset; s->y=foot;
        }
        break;
    }
    case W_ASCEND: case W_DESCEND: {
        bool up=s->phase==W_ASCEND, arrived=advance(s,distance,24,dt);
        s->x=wall; s->y=start+distance*(up?s->progress:1-s->progress);
        if(arrived) phase(s,up?W_CREST:W_RELEASE);
        break;
    }
    case W_CREST: case W_UNCREST: {
        bool up=s->phase==W_CREST;
        s->progress=clamp(s->progress+dt/crestSeconds,0,1);
        s->x=wall; s->y=top;
        if (up && s->progress>=1) { phase(s,W_ROOF); s->facing=s->side; s->x=wall+s->side*roofFoot; }
        else if (!up && 1-s->progress<=s->entryProgress) {
            phase(s,distance>0.01 && s->entryProgress==0?W_DESCEND:W_RELEASE);
        }
        break;
    }
    case W_ROOF: {
        bool arrived=advance(s,length,24,dt);
        s->x=wall+s->heading*(roofFoot+s->progress*length); s->y=top; s->facing=s->heading;
        if (arrived) {
            s->side=-s->heading;
            s->x=wallX(r,s->side); s->y=top;
            phase(s,W_UNCREST);
        }
        break;
    }
    case W_FINISHED: break;
    }
}
