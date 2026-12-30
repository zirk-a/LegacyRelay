package com.zirka.legacyrelay;

/** Browser features that desktop Chrome has and Android WebView lacks. A native feature is never replaced. */
final class Compat {
    private Compat(){}
    static final String SCRIPT="(function(){if(typeof window.Notification==='undefined'){var N=function Notification(){throw new TypeError('Notifications are not available');};N.permission='denied';N.maxActions=0;N.requestPermission=function(f){if(f)f('denied');return Promise.resolve('denied');};N.prototype=Object.create(EventTarget.prototype);Object.defineProperty(window,'Notification',{configurable:true,writable:true,value:N});}})();\n"
        +"(function(){function n(k,v){if(!navigator[k])try{Object.defineProperty(navigator,k,{configurable:true,enumerable:true,value:v});}catch(e){}}\n"
        +"function P(name,state){var t=new EventTarget();t.name=name;t.state=state;t.onchange=null;return t;}\n"
        +"n('permissions',{query:function(d){var k=d&&d.name;if(!k)return Promise.reject(new TypeError('name is required'));return Promise.resolve(P(k,k==='notifications'||k==='push'?'denied':'prompt'));}});\n"
        +"n('mediaSession',{metadata:null,playbackState:'none',setActionHandler:function(){},setPositionState:function(){},setMicrophoneActive:function(){},setCameraActive:function(){}});\n"
        +"if(typeof window.MediaMetadata==='undefined')try{window.MediaMetadata=function MediaMetadata(i){Object.assign(this,{title:'',artist:'',album:'',artwork:[]},i||{});};}catch(e){}})();\n"
        +"(function(){function d(t,n,f){if(t&&!t[n])try{Object.defineProperty(t,n,{configurable:true,writable:true,value:f});}catch(e){}}\n"
        +"d(Promise,'withResolvers',function(){var a,b,p=new this(function(x,y){a=x;b=y;});return{promise:p,resolve:a,reject:b};});\n"
        +"d(Promise,'try',function(f){var a=[].slice.call(arguments,1);return new this(function(r){r(f.apply(undefined,a));});});\n"
        +"d(Object,'groupBy',function(i,f){var o=Object.create(null),n=0;for(var x of i){var k=f(x,n++);(o[k]||(o[k]=[])).push(x);}return o;});\n"
        +"d(Map,'groupBy',function(i,f){var o=new Map(),n=0;for(var x of i){var k=f(x,n++),g=o.get(k);g?g.push(x):o.set(k,[x]);}return o;});\n"
        +"d(Array,'fromAsync',async function(i,f){var r=[],n=0;for await(var x of i)r.push(f?await f(x,n++):x);return r;});\n"
        +"d(URL,'parse',function(u,b){try{return new URL(u,b);}catch(e){return null;}});d(URL,'canParse',function(u,b){try{new URL(u,b);return true;}catch(e){return false;}});\n"
        +"d(AbortSignal,'any',function(l){var c=new AbortController();for(var s of l){if(s.aborted){c.abort(s.reason);break;}s.addEventListener('abort',function(){c.abort(this.reason);},{once:true,signal:c.signal});}return c.signal;});\n"
        +"d(RegExp,'escape',function(s){return String(s).replace(/[\\\\^$.*+?()[\\]{}|\\/-]/g,'\\\\$&');});\n"
        +"var S=Set.prototype;d(S,'union',function(o){var r=new Set(this),k=o.keys();for(var x;!(x=k.next()).done;)r.add(x.value);return r;});d(S,'intersection',function(o){var r=new Set();this.forEach(function(v){if(o.has(v))r.add(v);});return r;});\n"
        +"d(S,'difference',function(o){var r=new Set();this.forEach(function(v){if(!o.has(v))r.add(v);});return r;});d(S,'symmetricDifference',function(o){var r=new Set(this),k=o.keys();for(var x;!(x=k.next()).done;)this.has(x.value)?r.delete(x.value):r.add(x.value);return r;});\n"
        +"d(S,'isSubsetOf',function(o){for(var v of this)if(!o.has(v))return false;return true;});d(S,'isSupersetOf',function(o){var k=o.keys();for(var x;!(x=k.next()).done;)if(!this.has(x.value))return false;return true;});d(S,'isDisjointFrom',function(o){for(var v of this)if(o.has(v))return false;return true;});\n"
        +"var I=Object.getPrototypeOf(Object.getPrototypeOf([][Symbol.iterator]()));\n"
        +"d(I,'map',function*(f){var n=0;for(var x of this)yield f(x,n++);});d(I,'filter',function*(f){var n=0;for(var x of this)if(f(x,n++))yield x;});d(I,'take',function*(c){if(c<=0)return;for(var x of this){yield x;if(--c<=0)return;}});d(I,'drop',function*(c){for(var x of this)if(c-->0)continue;else yield x;});d(I,'flatMap',function*(f){var n=0;for(var x of this)yield*f(x,n++);});\n"
        +"d(I,'toArray',function(){return Array.from(this);});d(I,'forEach',function(f){var n=0;for(var x of this)f(x,n++);});d(I,'some',function(f){var n=0;for(var x of this)if(f(x,n++))return true;return false;});d(I,'every',function(f){var n=0;for(var x of this)if(!f(x,n++))return false;return true;});d(I,'find',function(f){var n=0;for(var x of this)if(f(x,n++))return x;});\n"
        +"d(I,'reduce',function(f,a){var n=0,h=arguments.length>1;for(var x of this){if(h)a=f(a,x,n);else{a=x;h=true;}n++;}return a;});if(typeof Iterator==='undefined'){var C=function Iterator(){};C.prototype=I;C.from=function(i){return i[Symbol.iterator]?i[Symbol.iterator]():i;};Object.defineProperty(window,'Iterator',{configurable:true,writable:true,value:C});}\n"
        +"})();\n";
}
