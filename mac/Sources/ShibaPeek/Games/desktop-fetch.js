// Coordinate values passed by AppKit are display points, measured from the top left of visibleFrame.
(() => {
    const world = $('world');
    const size = window.shibaDesktopConfig;
    const artScale = size.scale;
    const width = size.width / artScale, height = size.height / artScale;
    const viewBox = '0 0 ' + width + ' ' + height;
    const boundedValue = (value, low, high) => high < low ? (low + high) / 2 : clamp(value, low, high);
    const safeRoot = p => ({x: boundedValue(p.x, 106, width - 113), y: boundedValue(p.y, 136, height - 12)});
    const style = document.createElement('style');
    style.textContent = 'html,body,main,#field,#world {margin:0!important;padding:0!important;width:100%!important;height:100%!important;min-height:0!important;max-width:none!important;background:transparent!important;border:0!important;border-radius:0!important;overflow:hidden!important} header,footer,#handle,#world > rect,#shade {display:none!important} #guide,#sphere,#lipOverlay {pointer-events:none}';
    document.head.append(style);
    if (size.mirrored) world.style.transform = 'scaleX(-1)';
    world.setAttribute('preserveAspectRatio', 'none');
    world.setAttribute('viewBox', viewBox);
    const desired = safeRoot({x:(size.mirrored ? size.width - size.anchorX : size.anchorX) / artScale, y:size.anchorY / artScale});
    Object.assign(home, desired);
    ballRest = {x:home.x + pad.x, y:home.y + pad.y};
    installCoat(size.coat);
    // The original field is 760 x 355. Bound the dog's feet and the ball against this actual display.
    bounded = p => {
        const offset = contactOffset(p.x >= home.x ? 1 : -1);
        const feet = safeRoot({x:p.x - offset.x, y:p.y - offset.y});
        return {x:boundedValue(feet.x + offset.x, 12, width - 12), y:boundedValue(feet.y + offset.y, 12, height - 12)};
    };
    const originalReset = reset;
    reset = message => { originalReset(message); world.setAttribute('viewBox',viewBox); sample(0); };
    reset();
    function toScreen(p) {
        return {x:(size.mirrored ? width - p.x : p.x) * artScale, y:p.y*artScale};
    }
    function toArt(x,y) { return {x:(size.mirrored ? size.width - x : x)/artScale, y:y/artScale}; }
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
        const b=toScreen(ballPosition(playhead)), foot=toScreen(root);
        const next=[+b.x.toFixed(2),+b.y.toFixed(2),+foot.x.toFixed(2),+foot.y.toFixed(2),!!playing];
        const key=next.join(','); if (force || key!==last) {last=key;post(next);}
    }
    window.shibaDesktop = {
        aim(x,y){if(!playing){wakeDog();showAim(toArt(x,y));}},
        toss(x,y){if(!playing){wakeDog();launch(toArt(x,y));publish(performance.now(),true);}},
        cancel(){reset();publish(performance.now(),true);},
        grabDog(x,y){beginDogGrab(toArt(x,y));},
        moveDog(x,y){moveDogGrab(toArt(x,y),safeRoot,4/artScale);publish(performance.now(),true);},
        dropDog(x,y){
            const movedHome=endDogGrab(toArt(x,y),safeRoot,4/artScale);
            if(movedHome){const point=toScreen(home);post({home:[point.x,point.y]});}
            publish(performance.now(),true);
        },
        hitsDog, toScreen,
        tick(){const now=performance.now(); animate(now); publish(now);},
        update(){publish(performance.now(),true);}
    };
    publish(performance.now(),true);
})();
