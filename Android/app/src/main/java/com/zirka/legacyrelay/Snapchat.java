package com.zirka.legacyrelay;

import java.util.Iterator;
import java.util.Locale;
import org.json.JSONException;
import org.json.JSONObject;
import org.json.JSONTokener;

/** Snapchat Web rules shared with the iOS application: hosts, cookies and chat keys. */
final class Snapchat {
    static final String URL="https://web.snapchat.com/";
    static final String[] ORIGINS={"https://web.snapchat.com","https://www.snapchat.com","https://accounts.snapchat.com","https://snapchat.com"};
    private Snapchat(){}

    static boolean page(String host){
        String h=host==null?"":host.toLowerCase(Locale.ROOT);
        return h.equals("web.snapchat.com")||h.equals("www.snapchat.com");
    }

    static boolean cookieDomain(String domain){
        String d=domain.toLowerCase(Locale.ROOT).replaceFirst("^\\.+","");
        return d.equals("snapchat.com")||d.endsWith(".snapchat.com")||d.equals("snapkit.com")||d.endsWith(".snapkit.com");
    }

    /** Same limits as LegacyRelaySnapEELStorage.validate on iOS. */
    static JSONObject validate(JSONObject records)throws JSONException{
        if(records==null)return new JSONObject();
        if(records.length()>64)throw new JSONException("Invalid Snapchat session data");
        long total=0;
        for(Iterator<String> i=records.keys();i.hasNext();){
            String key=i.next();Object raw=records.get(key);
            if(!key.matches("uds\\.(e2eeIdentityKey|e2eeTempKey|e2eeIwekKey)\\.(shared|[0-9]{1,15})")||!(raw instanceof String))throw new JSONException("Invalid Snapchat session data");
            int size=ArchiveCrypto.bytes((String)raw).length;total+=size;
            if(size>262144||total>1048576)throw new JSONException("Invalid Snapchat session data");
        }
        return records;
    }

    static boolean hasIdentity(JSONObject records){
        for(Iterator<String> i=records.keys();i.hasNext();)if(i.next().startsWith("uds.e2eeIdentityKey."))return true;
        return false;
    }

    /** evaluateJavascript returns a JSON string that itself holds the JSON text. */
    static JSONObject decode(String value)throws JSONException{
        Object text=value==null?null:new JSONTokener(value).nextValue();
        if(!(text instanceof String))throw new JSONException("No Snapchat session data");
        JSONObject result=new JSONObject((String)text);
        if(!result.optBoolean("ok"))throw new JSONException("No Snapchat session data");
        return validate(result.getJSONObject("eelStorage"));
    }

    private static final String ORIGIN_CHECK="location.origin!=='https://web.snapchat.com'&&location.origin!=='https://www.snapchat.com'";

    static final String READ="(function(){try{if("+ORIGIN_CHECK+")return JSON.stringify({ok:false});"
        +"var out={};[['e2eeIdentityKey',localStorage],['e2eeTempKey',sessionStorage],['e2eeIwekKey',sessionStorage]].forEach(function(p){"
        +"var prefix='uds.'+p[0]+'.';for(var i=0;i<p[1].length;i++){var k=p[1].key(i);if(typeof k!=='string'||k.slice(0,prefix.length)!==prefix)continue;"
        +"var s=k.slice(prefix.length);if(s!=='shared'&&!/^[0-9]{1,15}$/.test(s))continue;var v=p[1].getItem(k);if(typeof v==='string')out[k]=v;}});"
        +"return JSON.stringify({ok:true,eelStorage:out});}catch(e){return JSON.stringify({ok:false});}})();";

    /** Existing keys are never replaced. Line separators are escaped for old engines. */
    static String install(JSONObject records)throws JSONException{
        String json=validate(records).toString().replace("\u2028","\\u2028").replace("\u2029","\\u2029");
        return "(function(){if("+ORIGIN_CHECK+")return;var r="+json+";Object.keys(r).forEach(function(k){"
            +"var s=k.split('.')[1]==='e2eeIdentityKey'?localStorage:sessionStorage;try{if(s.getItem(k)===null)s.setItem(k,r[k]);}catch(e){}});})();";
    }
}
