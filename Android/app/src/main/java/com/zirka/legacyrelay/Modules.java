package com.zirka.legacyrelay;

import java.io.BufferedInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.zip.GZIPInputStream;
import org.brotli.dec.BrotliInputStream;

/**
 * Snapchat's CDN always sends its WebAssembly modules Brotli-compressed, and some Android WebViews cannot read them.
 * These public files are downloaded here, unpacked on the device and handed to the page. No cookies are sent.
 */
final class Modules {
    private Modules(){}
    private static final int LIMIT=96*1024*1024,KEEP=12;

    static boolean handles(String method,String scheme,String host,String path){
        if(!"GET".equalsIgnoreCase(method)||!"https".equalsIgnoreCase(scheme)||host==null||path==null)return false;
        return host.toLowerCase(Locale.ROOT).endsWith(".sc-cdn.net")&&path.endsWith(".wasm");
    }
    static Map<String,String> headers(String origin){
        Map<String,String> h=new LinkedHashMap<>();h.put("Access-Control-Allow-Origin",origin);h.put("Vary","Origin");h.put("Cross-Origin-Resource-Policy","cross-origin");h.put("Cache-Control","max-age=86400");return h;
    }
    /** The unpacked module, from the cache when it is already there. */
    static synchronized File get(File cache,URL url,String userAgent,String origin)throws IOException{
        if(!cache.isDirectory()&&!cache.mkdirs())throw new IOException("cache unavailable");
        File done=new File(cache,name(origin+"\n"+url)+".wasm");
        if(done.isFile()&&done.length()>8){done.setLastModified(System.currentTimeMillis());return done;}
        File part=new File(cache,"download.part");
        HttpURLConnection c=(HttpURLConnection)url.openConnection();
        try{
            c.setConnectTimeout(20000);c.setReadTimeout(30000);c.setInstanceFollowRedirects(false);c.setUseCaches(false);
            c.setRequestProperty("Accept-Encoding","gzip, br");c.setRequestProperty("Origin",origin);if(userAgent!=null)c.setRequestProperty("User-Agent",userAgent);
            if(c.getResponseCode()!=200)throw new IOException("http "+c.getResponseCode());
            String allow=c.getHeaderField("Access-Control-Allow-Origin");
            if(!"*".equals(allow)&&!origin.equals(allow))throw new IOException("origin not allowed");
            String type=c.getContentEncoding();type=type==null?"identity":type.trim().toLowerCase(Locale.ROOT);
            long total=0;
            try(InputStream raw=new BufferedInputStream(c.getInputStream(),65536);InputStream in=open(raw,type);FileOutputStream out=new FileOutputStream(part)){
                byte[] b=new byte[65536];int n;boolean first=true;
                while((n=in.read(b))>0){
                    if(first){if(n<4||b[0]!=0||b[1]!='a'||b[2]!='s'||b[3]!='m')throw new IOException("not a module, encoding "+type);first=false;}
                    total+=n;if(total>LIMIT)throw new IOException("module too large");out.write(b,0,n);
                }
                if(first)throw new IOException("empty module");
            }
            if(!part.renameTo(done))throw new IOException("cache not writable");
        }finally{c.disconnect();part.delete();}
        trim(cache);return done;
    }
    private static InputStream open(InputStream raw,String type)throws IOException{
        switch(type){
            case "br":return new BrotliInputStream(raw,65536);
            case "gzip":case "x-gzip":return new GZIPInputStream(raw,65536);
            case "identity":case "":return raw;
            default:throw new IOException("unknown encoding "+type);
        }
    }
    private static void trim(File cache){
        File[] all=cache.listFiles();if(all==null||all.length<=KEEP)return;
        long[] age=new long[all.length];Integer[] order=new Integer[all.length];for(int i=0;i<all.length;i++){age[i]=all[i].lastModified();order[i]=i;}
        Arrays.sort(order,(a,b)->Long.compare(age[b],age[a]));for(int i=KEEP;i<order.length;i++)all[order[i]].delete();
    }
    private static String name(String text)throws IOException{
        try{byte[] d=MessageDigest.getInstance("SHA-256").digest(text.getBytes("UTF-8"));StringBuilder s=new StringBuilder();for(int i=0;i<16;i++)s.append(String.format(Locale.ROOT,"%02x",d[i]&255));return s.toString();}
        catch(java.security.NoSuchAlgorithmException e){throw new IOException(e);}
    }
    static InputStream stream(File f)throws IOException{return new FileInputStream(f);}
}
