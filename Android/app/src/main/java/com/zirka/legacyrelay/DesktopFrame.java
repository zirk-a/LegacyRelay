package com.zirka.legacyrelay;

import android.content.Context;
import android.view.View;
import android.widget.HorizontalScrollView;

/**
 * Holds a WebView as a 1280 x 900 desktop canvas that can be panned sideways.
 * The canvas keeps its width when the keyboard shortens the visible area.
 */
final class DesktopFrame extends HorizontalScrollView {
    static final int WIDTH=1280, HEIGHT=900;
    private String zoom="fit-height";
    private int tallest=0, lastWidth=0;

    DesktopFrame(Context context){super(context);setHorizontalScrollBarEnabled(true);setOverScrollMode(OVER_SCROLL_NEVER);}

    void setZoom(String value){zoom=value;tallest=0;requestLayout();}

    static int canvasWidth(String zoom,int visibleWidth,int fullHeight,float density){
        if("fit-width".equals(zoom))return visibleWidth;
        if("actual-size".equals(zoom))return Math.max(visibleWidth,Math.round(WIDTH*density));
        return Math.max(visibleWidth,Math.round(fullHeight*(float)WIDTH/HEIGHT));
    }

    @Override protected void onMeasure(int widthSpec,int heightSpec){
        int width=MeasureSpec.getSize(widthSpec), height=MeasureSpec.getSize(heightSpec);
        if(width!=lastWidth){lastWidth=width;tallest=0;} // Rotated: start again.
        tallest=Math.max(tallest,height);
        setMeasuredDimension(width,height);
        if(getChildCount()==0)return;
        View canvas=getChildAt(0);
        int canvasWidth=canvasWidth(zoom,width,tallest,getResources().getDisplayMetrics().density);
        canvas.measure(MeasureSpec.makeMeasureSpec(canvasWidth,MeasureSpec.EXACTLY),MeasureSpec.makeMeasureSpec(height,MeasureSpec.EXACTLY));
    }
}
