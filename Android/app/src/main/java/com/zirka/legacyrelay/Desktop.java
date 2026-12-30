package com.zirka.legacyrelay;

/** Makes a page see a desktop browser with a 1280 x 900 window. Runs before the page's own scripts. */
final class Desktop {
    private Desktop(){}

    static boolean identity(String userAgent){
        return userAgent!=null&&(userAgent.contains("Macintosh")||userAgent.contains("Windows NT")||userAgent.contains("X11;"));
    }

    static final String SCRIPT="(function(){'use strict';"
        +"var W="+DesktopFrame.WIDTH+",H="+DesktopFrame.HEIGHT+",ua=navigator.userAgent,chrome=/Chrome\\/(\\d+)/.exec(ua),mac=ua.indexOf('Macintosh')>=0;"
        +"function get(t,n,v){try{Object.defineProperty(t,n,{configurable:true,enumerable:true,get:function(){return v;}});return t[n]===v;}catch(e){return false;}}"
        +"function both(t,n,v){if(!t)return;if(!get(t,n,v))get(Object.getPrototypeOf(t),n,v);}"
        +"both(navigator,'platform',mac?'MacIntel':'Win32');both(navigator,'vendor',chrome?'Google Inc.':(mac?'Apple Computer, Inc.':''));both(navigator,'maxTouchPoints',0);"
        +"if(chrome){var b=[{brand:'Chromium',version:chrome[1]},{brand:'Google Chrome',version:chrome[1]},{brand:'Not_A Brand',version:'99'}],os=mac?'macOS':'Windows';"
        +"both(navigator,'userAgentData',{brands:b,mobile:false,platform:os,getHighEntropyValues:function(){return Promise.resolve({brands:b,mobile:false,platform:os,architecture:mac?'arm':'x86',bitness:'64',model:'',platformVersion:'15.0.0',uaFullVersion:chrome[1]+'.0.0.0',"
        +"fullVersionList:b.map(function(x){return{brand:x.brand,version:x.version+'.0.0.0'};})});},toJSON:function(){return{brands:b,mobile:false,platform:os};}});"
        +"if(!window.chrome)get(window,'chrome',{runtime:{}});}else both(navigator,'userAgentData',undefined);"
        +"both(screen,'width',W);both(screen,'height',H);both(screen,'availWidth',W);both(screen,'availHeight',H);get(window,'outerWidth',W);get(window,'outerHeight',H);"
        +"['Touch','TouchEvent','TouchList','ontouchstart'].forEach(function(n){[window,Object.getPrototypeOf(window)].forEach(function(t){try{var d=t&&Object.getOwnPropertyDescriptor(t,n);if(d&&d.configurable)delete t[n];}catch(e){}});});"
        +"if(window.top!==window)return;"
        +"var watch=null;function viewport(){var head=document.head;if(!head)return false;var all=head.querySelectorAll('meta[name=\"viewport\"]'),m=all[0];"
        +"if(!m){m=document.createElement('meta');m.setAttribute('name','viewport');head.insertBefore(m,head.firstChild);}"
        +"[].forEach.call(all.length?all:[m],function(x){if(x.getAttribute('content')!=='width='+W)x.setAttribute('content','width='+W);});return true;}"
        +"viewport();if(typeof MutationObserver!=='undefined'){watch=new MutationObserver(viewport);watch.observe(document.documentElement||document,{childList:true,subtree:true});}"
        +"window.addEventListener('load',function(){viewport();if(watch){watch.disconnect();watch=null;}},{once:true});"
        +"})();";
}
