// Coordinate values passed by AppKit are display points, measured from the top left of visibleFrame.
(() => {
    const world = $('world');
    const size = window.shibaDesktopConfig;
    let artScale = size.scale;
    let width = size.width / artScale, height = size.height / artScale;
    let left = 0, top = 0, resized = false;
    function setViewBox() { world.setAttribute('viewBox',[left,top,width,height].join(' ')); }
    const boundedValue = (value, low, high) => high < low ? (low + high) / 2 : clamp(value, low, high);
    const safeRoot = p => ({x: boundedValue(p.x, left+106, left+width-113), y: boundedValue(p.y, top+136, top+height-12)});
    const style = document.createElement('style');
    style.textContent = 'html,body,main,#field,#world {margin:0!important;padding:0!important;width:100%!important;height:100%!important;min-height:0!important;max-width:none!important;background:transparent!important;border:0!important;border-radius:0!important;overflow:hidden!important} header,footer,#handle,#world > rect,#shade {display:none!important} #guide,#sphere,#lipOverlay {pointer-events:none}';
    document.head.append(style);
    if (size.mirrored) world.style.transform = 'scaleX(-1)';
    world.setAttribute('preserveAspectRatio', 'none');
    setViewBox();
    const desired = safeRoot({x:(size.mirrored ? size.width - size.anchorX : size.anchorX) / artScale, y:size.anchorY / artScale});
    Object.assign(home, desired);
    ballRest = {x:home.x + pad.x, y:home.y + pad.y};
    installCoat(size.coat);
    // The original field is 760 x 355. Bound the dog's feet and the ball against this actual display.
    bounded = p => {
        const offset = contactOffset(p.x >= home.x ? 1 : -1);
        const feet = safeRoot({x:p.x - offset.x, y:p.y - offset.y});
        return {x:boundedValue(feet.x + offset.x, left+12, left+width-12), y:boundedValue(feet.y + offset.y, top+12, top+height-12)};
    };
    const originalReset = reset;
    reset = message => {
        // The next route starts in a zero-origin world. Preserve its on-screen home and ball.
        home.x-=left; home.y-=top; ballRest.x-=left; ballRest.y-=top;
        left=0; top=0;
        originalReset(message); setViewBox(); sample(0);
    };
    reset();
    function toScreen(p) {
        return {x:(size.mirrored ? width-(p.x-left) : p.x-left)*artScale, y:(p.y-top)*artScale};
    }
    function toArt(x,y) { return {x:left+(size.mirrored ? size.width-x : x)/artScale, y:top+y/artScale}; }
    // Keep an existing route continuous when zoomed. Pan only at an edge, keeping the ball
    // in the frame with the dog whenever their separation fits the display.
    function fittedOrigin(origin, span, foot, ball, before, after) {
        const low=foot+after-span, high=foot-before;
        const bothLow=Math.max(low,ball+12-span), bothHigh=Math.min(high,ball-12);
        return bothLow<=bothHigh ? boundedValue(origin,bothLow,bothHigh) : boundedValue(origin,low,high);
    }
    // SVG <image> hit tests include transparent corners. For the portrait/turn atlas consult its actual alpha.
    const masks = new Map();
    function paintedImage(image, x, y) {
        const url = image.href.baseVal;
        let mask = masks.get(url);
        if (!mask) {
            mask = {}; masks.set(url,mask);
            const img = new Image();
            img.onload = () => {
                const canvas = document.createElement('canvas'); canvas.width=img.width; canvas.height=img.height;
                const ctx=canvas.getContext('2d',{willReadFrequently:true}); ctx.drawImage(img,0,0);
                mask.ctx=ctx; mask.width=img.width; mask.height=img.height;
            };
            img.src=url;
        }
        if (!mask.ctx) return false;
        const local=new DOMPoint(x,y).matrixTransform(image.getScreenCTM().inverse());
        const ix=Math.floor((local.x-image.x.baseVal.value)/image.width.baseVal.value*mask.width);
        const iy=Math.floor((local.y-image.y.baseVal.value)/image.height.baseVal.value*mask.height);
        return ix>=0 && iy>=0 && ix<mask.width && iy<mask.height && mask.ctx.getImageData(ix,iy,1,1).data[3]>50;
    }
    function hitsDog(x,y) {
        for (const shape of document.elementsFromPoint(x,y)) {
            if (!$('dog').contains(shape)) continue;
            if (shape instanceof SVGImageElement) { if (paintedImage(shape,x,y)) return true; }
            else if (shape instanceof SVGGeometryElement) return true;
        }
        return false;
    }
    const post = data => window.webkit.messageHandlers.desktopFetch.postMessage(data);
    let last = '', lastReport = -100;
    function publish(now,force=false) {
        if (!force && now-lastReport < 32) return;
        lastReport=now;
        const ball=ballPosition(playhead);
        if(resized){
            const x=fittedOrigin(left,width,root.x,ball.x,106,113);
            const y=fittedOrigin(top,height,root.y,ball.y,136,12);
            if(x!==left || y!==top){left=x;top=y;setViewBox();}
        }
        const b=toScreen(ball), foot=toScreen(root);
        const next=[+b.x.toFixed(2),+b.y.toFixed(2),+foot.x.toFixed(2),+foot.y.toFixed(2),!!playing];
        const key=next.join(','); if (force || key!==last) {last=key;post(next);}
    }
    let attention = false, soloPress = null;
    window.shibaDesktop = {
        setAppearance(coat,scale){
            if(coat!==selected) installCoat(coat);
            if(scale!==artScale){
                const foot=toScreen(root);
                artScale=scale; width=size.width/scale; height=size.height/scale;
                left=root.x-(size.mirrored ? size.width-foot.x : foot.x)/scale;
                top=root.y-foot.y/scale;
                resized=true; setViewBox();
            }
            sample(playing ? playhead : 0); publish(performance.now(),true);
        },
        setAttention(value){
            window.shibaRest?.setBusy(value);
            if(playing && value!==attention){reviewHeld=value;lastStamp=0;}
            attention=value;
        },
        beginBall(x,y){
            soloPress = playing==='solo' ? {x,y} : null;
            if(soloPress) takeSoloBall();
            this.aim(x,y);
            publish(performance.now(),true);
        },
        keepPlayingSolo(){
            if(playing==='solo') solo.automatic=false;
        },
        aim(x,y){if(!playing){wakeDog();showAim(toArt(x,y));}},
        toss(x,y){
            if(playing) return;
            wakeDog();
            if(soloPress && Math.hypot(x-soloPress.x,y-soloPress.y)<4) reset();
            else launch(toArt(x,y));
            soloPress=null;
            if(playing && attention) reviewHeld=true;
            publish(performance.now(),true);
        },
        cancel(){reset();publish(performance.now(),true);},
        grabDog(x,y){beginDogGrab(toArt(x,y));},
        moveDog(x,y){moveDogGrab(toArt(x,y),safeRoot,4/artScale);publish(performance.now(),true);},
        dropDog(x,y){
            const movedHome=endDogGrab(toArt(x,y),safeRoot,4/artScale);
            if(playing && attention) reviewHeld=true;
            if(movedHome){const point=toScreen(home);post({home:[point.x,point.y]});}
            publish(performance.now(),true);
        },
        hitsDog, toScreen,
        tick(){const now=performance.now(); animate(now); publish(now);},
        update(){publish(performance.now(),true);}
    };
    window.shibaSoloTaken = () => post('soloTaken');
    window.shibaSoloEnded = () => post('soloEnded');
    if(size.mode==='manualSolo' || size.mode==='automaticSolo') startSoloPlay(size.mode==='automaticSolo');
    publish(performance.now(),true);
})();
