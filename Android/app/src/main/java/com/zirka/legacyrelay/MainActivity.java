package com.zirka.legacyrelay;

import android.app.*;
import android.os.*;
import android.content.*;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.net.nsd.*;
import android.net.wifi.WifiManager;
import android.text.InputType;
import android.text.TextUtils;
import android.view.*;
import android.webkit.*;
import android.widget.*;
import androidx.webkit.CookieManagerCompat;
import androidx.webkit.ScriptHandler;
import androidx.webkit.UserAgentMetadata;
import androidx.webkit.WebSettingsCompat;
import androidx.webkit.WebViewCompat;
import androidx.webkit.WebViewFeature;
import com.google.zxing.integration.android.IntentIntegrator;
import com.google.zxing.integration.android.IntentResult;
import org.json.*;
import java.io.*;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.time.*;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.concurrent.*;

public final class MainActivity extends Activity {
    private static final String DESKTOP="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/154.0.0.0 Safari/537.36";
    private static final int EXPORT=501, IMPORT=502;
    private static final int BLUE=0xff007aff, GRAY=0xff6d6d72;
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final Set<String> visited=new LinkedHashSet<>();
    private android.content.SharedPreferences prefs;
    private LinearLayout root, body;
    private WebView web;
    private DesktopFrame frame;
    private ScriptHandler keyInstaller;
    private String pendingKeys;
    private Site site;
    private String nativeUA;
    private byte[] pendingArchive;
    private String pendingName;
    private Site pendingImportSite;
    private boolean busy=false;
    private NsdManager nsd;
    private NsdManager.DiscoveryListener discovery;
    private WifiManager.MulticastLock multicast;
    private DeviceTransfer transfer;
    private AlertDialog discoveryDialog;
    private static final class Site {
        final String id,title,url;
        Site(String i,String t,String u){id=i;title=t;url=u;}
        boolean instagram(){return id.equals("instagram");}
        boolean snapchat(){return id.equals("snapchat")||Snapchat.page(host());}
        String host(){return URI.create(url).getHost().toLowerCase(Locale.ROOT);}
        String origin(){URI u=URI.create(url);return "https://"+host()+(u.getPort()==-1||u.getPort()==443?"":":"+u.getPort());}
        String schema(){return instagram()?"magnistra-session-v1":"legacyrelay-session-v1";}
        int kind(){return instagram()?1:snapchat()?2:3;}
        String provider(){return snapchat()?"snapchat":id;}
        String providerTitle(){return snapchat()?"Snapchat":title;}
        boolean accepts(int k){return k==kind()||(snapchat()&&k==3);}
        String filename(){return instagram()?"MagnistraSession.mgsession":snapchat()?"snapchat.mgsession":"custom.mgsession";}
        JSONObject json()throws JSONException{return new JSONObject().put("id",id).put("title",title).put("url",url);}
    }
    private static final Site INSTAGRAM=new Site("instagram","Instagram","https://www.instagram.com/accounts/login/");
    private static final Site SNAPCHAT=new Site("snapchat","Snapchat",Snapchat.URL);
    @Override public void onCreate(Bundle b){super.onCreate(b);prefs=getSharedPreferences("LegacyRelay",MODE_PRIVATE);showHome();}
    private int dp(float v){return Math.round(v*getResources().getDisplayMetrics().density);}
    private TextView label(String t,float size,int color){TextView v=new TextView(this);v.setText(t);v.setTextSize(size);v.setTextColor(color);return v;}
    private TextView button(String t,Runnable action){TextView v=label(t,17,BLUE);v.setGravity(Gravity.CENTER);v.setPadding(dp(10),0,dp(10),0);v.setMinHeight(dp(44));v.setOnClickListener(x->action.run());v.setClickable(true);v.setFocusable(true);return v;}
    private LinearLayout vertical(){LinearLayout l=new LinearLayout(this);l.setOrientation(LinearLayout.VERTICAL);return l;}
    private GradientDrawable rounded(int c,int r){GradientDrawable g=new GradientDrawable();g.setColor(c);g.setCornerRadius(dp(r));return g;}
    private void screen(String title,String left,Runnable back,String right,Runnable action){
        root=vertical();root.setBackgroundColor(Color.WHITE);setContentView(root);
        FrameLayout nav=new FrameLayout(this);root.addView(nav,new LinearLayout.LayoutParams(-1,dp(48)));
        TextView center=label(title,17,Color.BLACK);center.setTypeface(null,Typeface.BOLD);center.setGravity(Gravity.CENTER);center.setSingleLine(true);center.setEllipsize(TextUtils.TruncateAt.END);FrameLayout.LayoutParams cp=new FrameLayout.LayoutParams(-1,-1);cp.setMargins(dp(86),0,dp(86),0);nav.addView(center,cp);
        if(left!=null){TextView v=button(left,back);nav.addView(v,new FrameLayout.LayoutParams(-2,-1,Gravity.START));}
        if(right!=null){TextView v=button(right,action);nav.addView(v,new FrameLayout.LayoutParams(-2,-1,Gravity.END));}
        View line=new View(this);line.setBackgroundColor(0xffdedee0);root.addView(line,new LinearLayout.LayoutParams(-1,dp(1)));
        body=vertical();root.addView(body,new LinearLayout.LayoutParams(-1,0,1));
    }
    private List<Site> saved(){List<Site> r=new ArrayList<>();try{JSONArray a=new JSONArray(prefs.getString("sites","[]"));for(int i=0;i<a.length();i++){JSONObject o=a.getJSONObject(i);r.add(new Site(o.getString("id"),o.getString("title"),o.getString("url")));}}catch(Exception ignored){}return r;}
    private void saveSites(List<Site> a){JSONArray j=new JSONArray();try{for(Site s:a)j.put(s.json());prefs.edit().putString("sites",j.toString()).apply();}catch(Exception e){notice("Error","Could not save bookmark.");}}
    private void closeWeb(){if(web!=null){CookieManager.getInstance().flush();web.stopLoading();web.destroy();web=null;}frame=null;keyInstaller=null;site=null;visited.clear();}
    private void showHome(){if(busy||transfer!=null)return;closeWeb();screen("LegacyRelay",null,null,"Settings",this::showSettings);body.setPadding(dp(16),dp(20),dp(16),0);
        TextView def=label("DEFAULT SITES",12,GRAY);def.setTypeface(null,Typeface.BOLD);body.addView(def);LinearLayout row=new LinearLayout(this);row.setPadding(0,dp(12),0,0);body.addView(row,new LinearLayout.LayoutParams(-1,dp(100)));row.addView(tile(INSTAGRAM,"◎",()->open(INSTAGRAM),null),new LinearLayout.LayoutParams(dp(72),dp(88)));LinearLayout.LayoutParams sp=new LinearLayout.LayoutParams(dp(72),dp(88));sp.leftMargin=dp(12);row.addView(tile(SNAPCHAT,"👻",()->open(SNAPCHAT),null),sp);
        TextView cust=label("CUSTOM SITES",12,GRAY);cust.setTypeface(null,Typeface.BOLD);LinearLayout.LayoutParams h=new LinearLayout.LayoutParams(-1,-2);h.topMargin=dp(22);h.bottomMargin=dp(12);body.addView(cust,h);
        HorizontalScrollView scroll=new HorizontalScrollView(this);scroll.setHorizontalScrollBarEnabled(false);LinearLayout sites=new LinearLayout(this);scroll.addView(sites);body.addView(scroll,new LinearLayout.LayoutParams(-1,dp(88)));for(Site s:saved()){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(dp(72),dp(88));p.rightMargin=dp(12);sites.addView(tile(s,"🌐",()->open(s),()->bookmarkMenu(s)),p);}sites.addView(tile(null,"+",()->editSite(null),null),new LinearLayout.LayoutParams(dp(72),dp(88)));
    }
    private View tile(Site s,String symbol,Runnable tap,Runnable hold){LinearLayout item=vertical();item.setGravity(Gravity.CENTER_HORIZONTAL);item.setPadding(0,dp(3),0,0);View icon;
        int cover=s==null?0:s.instagram()?R.drawable.instagram_cover:s.id.equals("snapchat")?R.drawable.snapchat_cover:0;
        if(cover!=0){ImageView image=new ImageView(this);image.setImageResource(cover);image.setScaleType(ImageView.ScaleType.CENTER_CROP);image.setBackground(rounded(0xfff2f2f7,13));image.setClipToOutline(true);icon=image;}else{TextView v=label(symbol,30,Color.BLACK);v.setGravity(Gravity.CENTER);v.setBackground(rounded(0xfff2f2f7,13));icon=v;}item.addView(icon,new LinearLayout.LayoutParams(dp(58),dp(58)));TextView name=label(s==null?"Add Custom":s.title,12,Color.BLACK);name.setSingleLine();name.setEllipsize(TextUtils.TruncateAt.END);name.setGravity(Gravity.CENTER);LinearLayout.LayoutParams np=new LinearLayout.LayoutParams(-1,dp(21));np.topMargin=dp(4);item.addView(name,np);item.setContentDescription(s==null?"Add Custom":s.title);item.setOnClickListener(v->tap.run());if(hold!=null)item.setOnLongClickListener(v->{hold.run();return true;});return item;}
    private void showSettings(){screen("LegacyRelay Settings","‹ Back",this::showHome,null,null);body.setBackgroundColor(0xfff2f2f7);TextView r=label("Browser Engine                         WebView",16,Color.BLACK);r.setPadding(dp(16),dp(14),dp(16),dp(14));r.setBackground(rounded(Color.WHITE,12));LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.setMargins(dp(16),dp(24),dp(16),0);body.addView(r,p);}
    private void bookmarkMenu(Site s){new AlertDialog.Builder(this).setTitle(s.title).setItems(new String[]{"Open","Edit","Delete"},(d,i)->{if(i==0)open(s);else if(i==1)editSite(s);else new AlertDialog.Builder(this).setTitle("Delete "+s.title+"?").setNegativeButton("Cancel",null).setPositiveButton("Delete",(a,b)->{List<Site> list=saved();list.removeIf(x->x.id.equals(s.id));saveSites(list);showHome();}).show();}).show();}
    private EditText field(String hint,boolean password){EditText e=new EditText(this);e.setSingleLine(true);e.setHint(hint);e.setTextSize(16);e.setInputType(password?InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD:InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);if(password)e.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);return e;}
    private LinearLayout form(){LinearLayout l=vertical();l.setPadding(dp(24),dp(8),dp(24),dp(6));return l;}
    private void editSite(Site existing){LinearLayout f=form();EditText name=field("Name",false),url=field("https://example.com",false);url.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI);if(existing!=null){name.setText(existing.title);url.setText(existing.url);}f.addView(name);f.addView(url);new AlertDialog.Builder(this).setTitle(existing==null?"Add Custom Site":"Edit Custom Site").setView(f).setNegativeButton("Cancel",null).setPositiveButton("Save",(d,w)->{try{String text=url.getText().toString().trim();if(!text.contains("://"))text="https://"+text;URI u=URI.create(text);if(!"https".equalsIgnoreCase(u.getScheme())||u.getHost()==null||u.getUserInfo()!=null)throw new IllegalArgumentException();String t=name.getText().toString().trim();if(t.isEmpty())t=u.getHost();Site s=new Site(existing==null?"saved-"+UUID.randomUUID():existing.id,t,u.toString());List<Site> list=saved();if(existing==null)list.add(s);else for(int i=0;i<list.size();i++)if(list.get(i).id.equals(s.id)){list.set(i,s);break;}saveSites(list);showHome();}catch(Exception e){notice("Invalid URL","Enter a valid HTTPS web address.");}}).show();}
    private String mode(Site s){return prefs.getString("ua."+s.id,s.snapchat()?"desktop":"native");}
    private String userAgent(Site s){String m=mode(s);return m.equals("desktop")?DESKTOP:m.equals("imported")?prefs.getString("observed."+s.id,nativeUA):m.equals("custom")?prefs.getString("custom."+s.id,nativeUA):nativeUA;}
    private void open(Site s){
        String keys=pendingKeys;pendingKeys=null;closeWeb();site=s;screen(s.title,"‹ LegacyRelay",this::showHome,"•••",this::menu);
        web=new WebView(this);WebSettings settings=web.getSettings();nativeUA=settings.getUserAgentString();
        String ua=userAgent(s);boolean desktop=Desktop.identity(ua);
        settings.setJavaScriptEnabled(true);settings.setDomStorageEnabled(true);settings.setAllowFileAccess(false);settings.setAllowContentAccess(false);settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);settings.setMediaPlaybackRequiresUserGesture(false);
        settings.setUserAgentString(ua);settings.setUseWideViewPort(desktop);settings.setLoadWithOverviewMode(desktop);
        if(desktop){settings.setSupportZoom(true);settings.setBuiltInZoomControls(true);settings.setDisplayZoomControls(false);settings.setTextZoom(100);desktopHeaders(settings,ua);}
        boolean early=WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT);
        if(early&&desktop){WebViewCompat.addDocumentStartJavaScript(web,Desktop.SCRIPT,Collections.singleton("*"));WebViewCompat.addDocumentStartJavaScript(web,Compat.SCRIPT,Collections.singleton("*"));}
        if(early&&keys!=null)keyInstaller=WebViewCompat.addDocumentStartJavaScript(web,keys,new HashSet<>(Arrays.asList("https://web.snapchat.com","https://www.snapchat.com")));
        CookieManager.getInstance().setAcceptCookie(true);CookieManager.getInstance().setAcceptThirdPartyCookies(web,false);
        web.setWebChromeClient(new WebChromeClient(){@Override public boolean onConsoleMessage(ConsoleMessage m){if(m.messageLevel()==ConsoleMessage.MessageLevel.ERROR){String text=m.message();log("page error "+hostOf(m.sourceId())+": "+text.substring(0,Math.min(text.length(),200)).replaceAll("https?://\\S+","[url]"));}return true;}});
        boolean modules=s.snapchat();if(modules)moduleOrigin=originOf(s.url);
        // Requests made by the site's service worker do not pass through the WebView client.
        ServiceWorkerController.getInstance().setServiceWorkerClient(new ServiceWorkerClient(){@Override public WebResourceResponse shouldInterceptRequest(WebResourceRequest r){return modules?module(r,ua):null;}});
        web.setWebViewClient(new WebViewClient(){
            @Override public boolean shouldOverrideUrlLoading(WebView w,WebResourceRequest r){String scheme=r.getUrl().getScheme();return !"https".equalsIgnoreCase(scheme)&&!"http".equalsIgnoreCase(scheme);}
            @Override public WebResourceResponse shouldInterceptRequest(WebView w,WebResourceRequest r){return modules?module(r,ua):null;}
            @Override public void onPageStarted(WebView w,String u,android.graphics.Bitmap icon){if(modules)moduleOrigin=originOf(u);log("page started "+hostOf(u));if(!early&&desktop){w.evaluateJavascript(Desktop.SCRIPT,null);w.evaluateJavascript(Compat.SCRIPT,null);}if(!early&&keys!=null)w.evaluateJavascript(keys,null);}
            @Override public void onPageFinished(WebView w,String u){log("page finished "+hostOf(u));if(site!=s)return;if(keyInstaller!=null&&matchesSite(s,u)){keyInstaller.remove();keyInstaller=null;}if(remembers(s,u)){visited.add(u);if(visited.size()>30)visited.remove(visited.iterator().next());}}
            @Override public void onReceivedError(WebView w,WebResourceRequest r,WebResourceError e){if(r.isForMainFrame()||String.valueOf(e.getDescription()).contains("DECODING"))log("load error "+e.getErrorCode()+" "+e.getDescription()+" "+r.getUrl().getHost()+(r.isForMainFrame()?"":" ."+extension(r.getUrl())));}
            @Override public void onReceivedHttpError(WebView w,WebResourceRequest r,WebResourceResponse e){log("http "+e.getStatusCode()+(r.isForMainFrame()?" page ":" resource ")+r.getUrl().getHost());}
            @Override public boolean onRenderProcessGone(WebView w,RenderProcessGoneDetail d){log("page process ended crash="+d.didCrash());if(w==web){closeWeb();showHome();notice("Page closed","Android closed this page, usually because memory was low. Open it again.");}return true;}
        });
        if(desktop){frame=new DesktopFrame(this);frame.setZoom(prefs.getString("zoom."+s.id,"fit-height"));frame.addView(web,new ViewGroup.LayoutParams(-2,-1));body.addView(frame,new LinearLayout.LayoutParams(-1,-1));}
        else body.addView(web,new LinearLayout.LayoutParams(-1,-1));
        android.content.pm.PackageInfo engine=WebViewCompat.getCurrentWebViewPackage(this);
        log("open "+s.host()+" desktop="+desktop+" early="+early+" webview="+(engine==null?"unknown":engine.versionName));
        web.loadUrl(s.url);
    }
    private volatile String moduleOrigin="https://www.snapchat.com";
    private static String extension(Uri u){String p=u.getLastPathSegment();int dot=p==null?-1:p.lastIndexOf('.');return dot<0||p.length()-dot>9?"-":p.substring(dot+1);}
    private static String originOf(String url){try{URI u=URI.create(url);return "https".equalsIgnoreCase(u.getScheme())&&Snapchat.page(u.getHost())?"https://"+u.getHost().toLowerCase(Locale.ROOT):"https://www.snapchat.com";}catch(Exception e){return "https://www.snapchat.com";}}
    /** Runs on a WebView background thread. Null lets WebView load the file itself. */
    private WebResourceResponse module(WebResourceRequest r,String ua){
        Uri u=r.getUrl();if(!Modules.handles(r.getMethod(),u.getScheme(),u.getHost(),u.getPath()))return null;
        try{long t=System.currentTimeMillis();String origin=moduleOrigin;File f=Modules.get(new File(getCacheDir(),"modules"),new java.net.URL(u.toString()),ua,origin);
            log("module ready "+f.length()/1024+" KB in "+(System.currentTimeMillis()-t)+" ms");
            return new WebResourceResponse("application/wasm",null,200,"OK",Modules.headers(origin),Modules.stream(f));
        }catch(IOException|RuntimeException|LinkageError e){log("module failed "+e.getClass().getSimpleName()+" "+e.getMessage());return null;}
    }
    // Diagnostics for logcat only: hosts and error texts, never full addresses, cookies or keys.
    private static void log(String text){android.util.Log.i("LegacyRelay",text);}
    private static String hostOf(String url){try{String h=Uri.parse(url).getHost();return h==null?"-":h;}catch(Exception e){return "-";}}
    // Without this, the request headers still say "Android WebView, mobile".
    private static void desktopHeaders(WebSettings settings,String ua){
        java.util.regex.Matcher m=java.util.regex.Pattern.compile("Chrome/(\\d+)").matcher(ua);
        if(!m.find()||!WebViewFeature.isFeatureSupported(WebViewFeature.USER_AGENT_METADATA))return;
        String major=m.group(1),full=major+".0.0.0";
        List<UserAgentMetadata.BrandVersion> brands=new ArrayList<>();
        for(String name:new String[]{"Chromium","Google Chrome"})brands.add(new UserAgentMetadata.BrandVersion.Builder().setBrand(name).setMajorVersion(major).setFullVersion(full).build());
        brands.add(new UserAgentMetadata.BrandVersion.Builder().setBrand("Not_A Brand").setMajorVersion("99").setFullVersion("99.0.0.0").build());
        boolean mac=ua.contains("Macintosh");
        try{WebSettingsCompat.setUserAgentMetadata(settings,new UserAgentMetadata.Builder().setBrandVersionList(brands).setFullVersion(full).setPlatform(mac?"macOS":"Windows").setPlatformVersion("15.0.0").setArchitecture(mac?"arm":"x86").setBitness(64).setModel("").setMobile(false).build());}catch(RuntimeException e){log("desktop headers unavailable");}
    }
    private boolean remembers(Site s,String url){try{URI u=URI.create(url);return matchesSite(s,url)||(s.snapchat()&&"https".equalsIgnoreCase(u.getScheme())&&u.getHost()!=null&&u.getUserInfo()==null&&Snapchat.cookieDomain(u.getHost()));}catch(Exception e){return false;}}
    private boolean matchesSite(Site s,String url){try{URI u=URI.create(url);return "https".equalsIgnoreCase(u.getScheme())&&u.getUserInfo()==null&&(s.snapchat()?Snapchat.page(u.getHost()):s.host().equalsIgnoreCase(u.getHost()));}catch(Exception e){return false;}}
    private void menu(){
        if(busy||site==null)return;
        List<String> names=new ArrayList<>();List<Runnable> actions=new ArrayList<>();
        names.add("Export Session");actions.add(()->prepareExport(false));
        names.add("Send to Device");actions.add(()->prepareExport(true));
        names.add("Import Session");actions.add(this::pickImport);
        names.add("User-Agent…");actions.add(this::pickUA);
        if(frame!=null){names.add("Desktop Zoom…");actions.add(this::pickZoom);}
        names.add("Reload Login Page");actions.add(()->web.loadUrl(site.url));
        names.add("Clear Session");actions.add(this::clearSession);
        new AlertDialog.Builder(this).setTitle(site.title).setItems(names.toArray(new String[0]),(d,i)->actions.get(i).run()).setNegativeButton("Cancel",null).show();
    }
    private void pickZoom(){Site s=site;String[] values={"fit-height","fit-width","actual-size"};new AlertDialog.Builder(this).setTitle("Desktop Zoom").setItems(new String[]{"Fit Height (default)","Fit Width","100% Desktop Size"},(d,i)->{prefs.edit().putString("zoom."+s.id,values[i]).apply();if(site==s&&web!=null)open(s);}).setNegativeButton("Cancel",null).show();}
    private void useUA(Site s,String mode){prefs.edit().putString("ua."+s.id,mode).remove("observed."+s.id).apply();if(site==s)open(s);}
    private void pickUA(){Site s=site;new AlertDialog.Builder(this).setTitle("User-Agent").setItems(new String[]{"Native WebView","Chrome macOS (Desktop)","Custom…"},(d,i)->{if(i==0)useUA(s,"native");else if(i==1)useUA(s,"desktop");else customUA(s,prefs.getString("custom."+s.id,userAgent(s)));}).setNegativeButton("Cancel",null).show();}
    private void customUA(Site s,String draft){LinearLayout f=form();EditText e=field("Mozilla/5.0 …",false);e.setText(draft);f.addView(e);new AlertDialog.Builder(this).setTitle("Custom User-Agent").setMessage("Used only by this bookmark. Desktop identities use the desktop canvas.").setView(f).setNegativeButton("Cancel",null).setPositiveButton("Save",(d,w)->{String v=e.getText().toString().trim();if(!v.matches("[\\x20-\\x7e]{1,512}")){new AlertDialog.Builder(this).setTitle("Invalid User-Agent").setMessage("Enter one line of up to 512 standard characters, without accents or emoji.").setNegativeButton("Cancel",null).setPositiveButton("Edit",(x,y)->customUA(s,v)).show();return;}prefs.edit().putString("custom."+s.id,v).apply();useUA(s,"custom");}).show();}
    private void notice(String t,String m){if(!isFinishing())new AlertDialog.Builder(this).setTitle(t).setMessage(m).setPositiveButton("OK",null).show();}
    @Override public void onBackPressed(){if(busy||transfer!=null)return;if(web!=null&&web.canGoBack()){web.goBack();return;}showHome();}
    // CookieManagerCompat returns cookie attributes from the application's own WebView only.
    private JSONArray readCookies(Site s)throws Exception{if(!WebViewFeature.isFeatureSupported(WebViewFeature.GET_COOKIE_INFO))throw new IllegalStateException("Update Android System WebView to a version supporting cookie attributes.");CookieManager cm=CookieManager.getInstance();LinkedHashSet<String> urls=new LinkedHashSet<>();if(s.snapchat())for(String o:Snapchat.ORIGINS)urls.add(o+"/");else urls.add(s.origin()+"/");urls.add(s.url);urls.addAll(visited);if(web.getUrl()!=null&&matchesSite(s,web.getUrl()))urls.add(web.getUrl());Map<String,JSONObject> all=new LinkedHashMap<>();for(String url:urls){if(!remembers(s,url))continue;for(String line:CookieManagerCompat.getCookieInfo(cm,url)){if(s.snapchat()&&line.toLowerCase(Locale.ROOT).matches("(?s).*;\\s*partitioned\\s*(;.*)?"))continue;JSONObject c=parseCookie(line,URI.create(url));if(domainMatches(s,c.getString("domain")))all.put(c.getString("domain")+"\n"+c.getString("path")+"\n"+c.getString("name"),c);}}JSONArray a=new JSONArray();for(JSONObject c:all.values())a.put(c);return a;}
    private static boolean domainMatches(Site s,String d){if(s.snapchat())return Snapchat.cookieDomain(d);String host=s.host(),v=d.toLowerCase(Locale.ROOT).replaceFirst("^\\.+","");return v.contains(".")&&(host.equals(v)||host.endsWith("."+v));}
    private static JSONObject parseCookie(String text,URI url)throws Exception{String[] a=text.split(";",-1);int eq=a[0].indexOf('=');if(eq<1)throw new IllegalArgumentException("Invalid cookie format");String name=a[0].substring(0,eq).trim(),value=a[0].substring(eq+1).trim(),domain=url.getHost(),path="/";boolean secure=false,http=false;Long exp=null;for(int i=1;i<a.length;i++){String v=a[i].trim();int j=v.indexOf('=');String k=(j<0?v:v.substring(0,j)).trim().toLowerCase(Locale.ROOT),x=j<0?"":v.substring(j+1).trim();switch(k){case "domain":domain=x;break;case "path":path=x;break;case "secure":secure=true;break;case "httponly":http=true;break;case "expires":try{exp=ZonedDateTime.parse(x,DateTimeFormatter.RFC_1123_DATE_TIME).toEpochSecond();}catch(Exception e){throw new IllegalArgumentException("Unsupported cookie expiry format");}break;case "max-age":exp=Instant.now().getEpochSecond()+Long.parseLong(x);break;case "partitioned":throw new IllegalArgumentException("Partitioned cookies cannot be represented in this archive format");}}
        return new JSONObject().put("name",name).put("value",value).put("domain",domain).put("path",path).put("secure",secure).put("httpOnly",http).put("sessionOnly",exp==null).put("expires",exp==null?JSONObject.NULL:exp);}
    // {address that owns the cookie, cookie text}
    private static String[] cookieLine(Site s,JSONObject c,boolean clear)throws Exception{String name=c.getString("name"),value=c.getString("value"),domain=c.getString("domain"),path=c.getString("path");if(!domainMatches(s,domain)||name.isEmpty()||name.length()>1024||value.length()>65536||!path.startsWith("/")||!name.matches("[^\\s=;\\p{Cntrl}]+")||value.matches("(?s).*[;\\p{Cntrl}].*")||domain.matches("(?s).*[;\\s\\p{Cntrl}].*")||path.matches("(?s).*[;\\p{Cntrl}].*"))throw new IllegalArgumentException("Cookie does not match the bookmark");String line=name+"="+(clear?"":value)+"; Path="+path;boolean shared=domain.startsWith(".")||(!s.snapchat()&&!domain.equalsIgnoreCase(s.host()));if(shared)line+="; Domain="+domain;if(c.getBoolean("secure"))line+="; Secure";if(c.getBoolean("httpOnly"))line+="; HttpOnly";if(clear)line+="; Max-Age=0";else if(!c.getBoolean("sessionOnly")&&!c.isNull("expires"))line+="; Expires="+DateTimeFormatter.RFC_1123_DATE_TIME.format(Instant.ofEpochSecond(c.getLong("expires")).atZone(ZoneOffset.UTC));return new String[]{s.snapchat()?"https://"+domain.replaceFirst("^\\.+","")+"/":s.origin()+"/",line};}
    private static boolean expired(JSONObject c)throws JSONException{return !c.getBoolean("sessionOnly")&&!c.isNull("expires")&&c.getLong("expires")<=Instant.now().getEpochSecond();}
    private void clearSession(){Site s=site;new AlertDialog.Builder(this).setTitle("Clear "+s.title+"?").setMessage("Remove this bookmark's cookies from LegacyRelay.").setNegativeButton("Cancel",null).setPositiveButton("Clear",(d,w)->{try{JSONArray a=readCookies(s);List<String[]> lines=new ArrayList<>();for(int i=0;i<a.length();i++)lines.add(cookieLine(s,a.getJSONObject(i),true));writeCookies(s,lines,()->{for(String o:s.snapchat()?Snapchat.ORIGINS:new String[]{s.origin()})WebStorage.getInstance().deleteOrigin(o);SharedPreferences.Editor e=prefs.edit().remove("observed."+s.id);if(mode(s).equals("imported"))e.remove("ua."+s.id);e.apply();if(site==s)open(s);});}catch(Exception e){notice("Clear Failed",e.getMessage());}}).show();}
    private void writeCookies(Site s,List<String[]> lines,Runnable done){busy=true;CookieManager cm=CookieManager.getInstance();writeNext(cm,s,lines,0,done);}
    private void writeNext(CookieManager cm,Site s,List<String[]> lines,int i,Runnable done){if(i>=lines.size()){cm.flush();busy=false;done.run();return;}cm.setCookie(lines.get(i)[0],lines.get(i)[1],ok->{if(!ok){busy=false;notice("Cookie update failed","Android WebView rejected a cookie. The cookie store may be partially updated.");return;}writeNext(cm,s,lines,i+1,done);});}
    private interface Credentials{void run(String user,String password);}
    private void credentials(boolean seal,Credentials cb){LinearLayout f=form();EditText u=field("Session username",false),p=field("Session password",true),c=field("Confirm session password",true);f.addView(u);f.addView(p);if(seal)f.addView(c);new AlertDialog.Builder(this).setTitle(seal?"Protect Session":"Unlock Session").setMessage("Use credentials for this encrypted .mgsession file, not your website credentials.").setView(f).setNegativeButton("Cancel",null).setPositiveButton(seal?"Continue":"Unlock",(d,w)->{String user=u.getText().toString(),pass=p.getText().toString();if(seal&&!pass.equals(c.getText().toString())){notice("Protect Session","The session passwords do not match.");return;}u.setText("");p.setText("");c.setText("");cb.run(user,pass);}).show();}
    private void prepareExport(boolean send){Site s=site;if(web==null||!matchesSite(s,web.getUrl())){notice("Export Session","Open the selected website first.");return;}new AlertDialog.Builder(this).setTitle("Export Session").setMessage("Export only your own signed-in session. The encrypted file grants access to your account if its credentials are shared. Continue?").setNegativeButton("Cancel",null).setPositiveButton("Continue",(d,w)->{if(site!=s||web==null)return;if(!s.snapchat()){exportSession(s,send,null);return;}web.evaluateJavascript(Snapchat.READ,v->{if(site!=s||web==null)return;try{JSONObject keys=Snapchat.decode(v);if(!Snapchat.hasIdentity(keys)){notice("Export Session","The chat keys are not ready. Wait until your chats appear, then export again.");return;}exportSession(s,send,keys);}catch(Exception e){notice("Export Failed","Could not access Snapchat session data. Reload Snapchat Web and try again.");}});}).show();}
    private void exportSession(Site s,boolean send,JSONObject keys){try{JSONArray cookies=readCookies(s);if(cookies.length()==0){notice("No Session","Log in first.");return;}String ua=web.getSettings().getUserAgentString();String lang=Locale.getDefault().toLanguageTag();boolean desktop=Desktop.identity(ua);JSONObject doc=new JSONObject().put("format",s.schema()).put("version",1).put("exportedAt",Instant.now().toString()).put("profile",new JSONObject().put("type",s.instagram()?"native":desktop?"chromeMacOS":"native").put("userAgent",ua).put("pageLanguage",lang)).put("cookies",cookies);if(!s.instagram())doc.put("provider",s.provider()).put("providerTitle",s.providerTitle()).put("browserProfile",desktop?"chromeMacOS":"native");if(keys!=null)doc.put("eelStorage",keys);byte[] content=ArchiveCrypto.bytes(doc.toString()),metadata=ArchiveCrypto.bytes(new JSONObject().put("origin",s.origin()).put("schema",s.schema()).toString());credentials(true,(user,pass)->{busy=true;worker.execute(()->{byte[] cred=null;try{cred=ArchiveCrypto.credentials(user,pass);byte[] encrypted=ArchiveCrypto.seal(content,metadata,s.kind(),cred);runOnUiThread(()->{busy=false;pendingArchive=encrypted;pendingName=s.filename();if(send)transferOptions();else saveArchive();});}catch(Exception e){runOnUiThread(()->{busy=false;notice("Export Failed","Could not protect this session.");});}finally{ArchiveCrypto.wipe(content);ArchiveCrypto.wipe(cred);}});});}catch(Exception e){notice("Export Failed",e.getMessage());}}
    private void saveArchive(){Intent i=new Intent(Intent.ACTION_CREATE_DOCUMENT).setType("application/octet-stream").addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_TITLE,pendingName);startActivityForResult(i,EXPORT);}
    private void pickImport(){pendingImportSite=site;Intent i=new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*").addCategory(Intent.CATEGORY_OPENABLE);startActivityForResult(i,IMPORT);}
    private byte[] readArchive(Uri uri)throws IOException{try(InputStream in=getContentResolver().openInputStream(uri);ByteArrayOutputStream out=new ByteArrayOutputStream()){if(in==null)throw new IOException();byte[] buf=new byte[16384];int n;while((n=in.read(buf))!=-1){if(out.size()+(long)n>ArchiveCrypto.HEADER+ArchiveCrypto.MAX)throw new IOException("Session too large");out.write(buf,0,n);}return out.toByteArray();}}
    private void importArchive(Uri uri,Site s){if(s==null||s!=site)return;credentials(false,(u,p)->{busy=true;worker.execute(()->{byte[] cred=null;ArchiveCrypto.Opened opened=null;try{cred=ArchiveCrypto.credentials(u,p);opened=ArchiveCrypto.open(readArchive(uri),cred);JSONObject md=new JSONObject(new String(opened.metadata,StandardCharsets.UTF_8));if(!s.accepts(opened.kind)||!(s.origin().equals(md.getString("origin"))||(s.snapchat()&&Snapchat.page(URI.create(md.getString("origin")).getHost())))||!s.schema().equals(md.getString("schema")))throw new IllegalArgumentException();JSONObject j=new JSONObject(new String(opened.content,StandardCharsets.UTF_8));if(!s.schema().equals(j.getString("format"))||j.getInt("version")!=1)throw new IllegalArgumentException();JSONArray cookies=j.getJSONArray("cookies");if(cookies.length()==0||cookies.length()>5000)throw new IllegalArgumentException();List<String[]> lines=new ArrayList<>();for(int n=0;n<cookies.length();n++){JSONObject c=cookies.getJSONObject(n);String[] line=cookieLine(s,c,false);if(!expired(c))lines.add(line);}if(lines.isEmpty())throw new IllegalArgumentException();String keys=s.snapchat()?Snapchat.install(j.optJSONObject("eelStorage")):null;String ua=j.getJSONObject("profile").getString("userAgent");if(ua.contains("\n")||ua.contains("\r")||ua.length()>4096)throw new IllegalArgumentException();runOnUiThread(()->{busy=false;if(site!=s)return;if(!ua.isEmpty())prefs.edit().putString("ua."+s.id,"imported").putString("observed."+s.id,ua).apply();writeCookies(s,lines,()->{if(site!=s)return;pendingKeys=keys;open(s);notice("Session Imported","The encrypted session was unlocked and imported.");});});}catch(Exception e){runOnUiThread(()->{busy=false;notice("Import Failed","Incorrect credentials, invalid archive or cookies for a different website.");});}finally{ArchiveCrypto.wipe(cred);if(opened!=null){ArchiveCrypto.wipe(opened.metadata);ArchiveCrypto.wipe(opened.content);}}});});}
    @Override protected void onActivityResult(int request,int result,Intent data){super.onActivityResult(request,result,data);IntentResult scan=IntentIntegrator.parseActivityResult(request,result,data);if(scan!=null){if(scan.getContents()!=null&&pendingArchive!=null)startTransfer(scan.getContents());else discardArchive();return;}if(request==EXPORT){if(result==RESULT_OK&&data!=null&&pendingArchive!=null){try(OutputStream out=getContentResolver().openOutputStream(data.getData(),"w")){if(out==null)throw new IOException();out.write(pendingArchive);notice("Session Exported","Encrypted .mgsession saved.");}catch(Exception e){notice("Export Failed","Could not save the selected file.");}}discardArchive();}else if(request==IMPORT&&result==RESULT_OK&&data!=null)importArchive(data.getData(),pendingImportSite);}
    private void discardArchive(){ArchiveCrypto.wipe(pendingArchive);pendingArchive=null;pendingName=null;}
    private void transferOptions(){new AlertDialog.Builder(this).setTitle("Send to Device").setItems(new String[]{"Find via Wi-Fi","Scan QR Code"},(d,i)->{if(i==0)discover();else if(i==1)new IntentIntegrator(this).setDesiredBarcodeFormats(IntentIntegrator.QR_CODE).setPrompt("Scan the Magnistra pairing QR code").setBeepEnabled(false).setOrientationLocked(false).initiateScan();}).setNegativeButton("Cancel",(d,w)->discardArchive()).setOnCancelListener(d->discardArchive()).show();}
    private void stopDiscovery(){if(discovery!=null&&nsd!=null)try{nsd.stopServiceDiscovery(discovery);}catch(Exception ignored){}discovery=null;if(multicast!=null&&multicast.isHeld())multicast.release();multicast=null;}
    private void discover(){LinearLayout f=form();f.addView(label("Open Magnistra IMPORT on the older device and select Wi-Fi. Both devices must be on the same network.",14,GRAY));discoveryDialog=new AlertDialog.Builder(this).setTitle("Find via Wi-Fi").setView(f).setNegativeButton("Cancel",(d,w)->discardArchive()).create();discoveryDialog.setOnCancelListener(d->discardArchive());discoveryDialog.setOnDismissListener(d->stopDiscovery());discoveryDialog.show();try{WifiManager wifi=(WifiManager)getApplicationContext().getSystemService(WIFI_SERVICE);multicast=wifi.createMulticastLock("LegacyRelay-MGX");multicast.acquire();nsd=(NsdManager)getSystemService(NSD_SERVICE);Set<String> found=new HashSet<>();discovery=new NsdManager.DiscoveryListener(){public void onDiscoveryStarted(String t){}public void onDiscoveryStopped(String t){}public void onStartDiscoveryFailed(String t,int e){runOnUiThread(()->f.addView(label("Discovery unavailable. Use Scan QR Code instead.",14,GRAY)));}public void onStopDiscoveryFailed(String t,int e){}public void onServiceLost(NsdServiceInfo info){}public void onServiceFound(NsdServiceInfo info){if(!found.add(info.getServiceName()))return;try{nsd.resolveService(info,new NsdManager.ResolveListener(){public void onResolveFailed(NsdServiceInfo i,int e){}public void onServiceResolved(NsdServiceInfo i){byte[] qr=i.getAttributes().get("qr");if(qr==null)return;String code=new String(qr,StandardCharsets.UTF_8);runOnUiThread(()->{if(discoveryDialog==null||!discoveryDialog.isShowing())return;f.addView(button(i.getServiceName(),()->{discoveryDialog.dismiss();startTransfer(code);}));});}});}catch(Exception ignored){}}};nsd.discoverServices("_mgtransfer._tcp.",NsdManager.PROTOCOL_DNS_SD,discovery);}catch(Exception e){f.addView(label("Discovery unavailable. Use Scan QR Code instead.",14,GRAY));}}
    private void startTransfer(String qr){if(pendingArchive==null||transfer!=null)return;stopDiscovery();byte[] archive=pendingArchive;String name=pendingName;DeviceTransfer t=new DeviceTransfer();transfer=t;ProgressDialog progress=new ProgressDialog(this);progress.setTitle("Send to Device");progress.setMessage("Connecting securely…");progress.setCancelable(false);progress.setButton(DialogInterface.BUTTON_NEGATIVE,"Cancel",(d,w)->t.close());progress.show();worker.execute(()->{String error=null;try{t.run(qr,name,archive,new DeviceTransfer.Approval(){public void status(String text){runOnUiThread(()->{if(progress.isShowing())progress.setMessage(text);});}public boolean confirm(int code)throws Exception{CountDownLatch latch=new CountDownLatch(1);boolean[] ok={false};runOnUiThread(()->{progress.hide();AlertDialog a=new AlertDialog.Builder(MainActivity.this).setTitle(String.format(Locale.US,"%06d",code)).setMessage("Compare this code with Magnistra. Confirm on both devices only if the six digits match.").setNegativeButton("Cancel",(d,w)->latch.countDown()).setPositiveButton("Codes match — Continue",(d,w)->{ok[0]=true;latch.countDown();}).setOnCancelListener(d->latch.countDown()).create();a.show();new Handler(Looper.getMainLooper()).postDelayed(()->{if(a.isShowing())a.dismiss();latch.countDown();},24000);});boolean answer=latch.await(25,TimeUnit.SECONDS)&&ok[0];if(answer)runOnUiThread(progress::show);return answer;}});}catch(Exception e){error=e.getMessage();if(error==null)error="Encrypted transfer failed.";}String result=error;runOnUiThread(()->{progress.dismiss();transfer=null;discardArchive();notice(result==null?"Transfer complete":"Transfer Failed",result==null?"File saved in Magnistra Documents.":result);});});}
    @Override protected void onDestroy(){stopDiscovery();if(transfer!=null)transfer.close();discardArchive();closeWeb();worker.shutdownNow();super.onDestroy();}
}
