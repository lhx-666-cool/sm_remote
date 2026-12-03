package com.limelight;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.view.View;

final class NnRailIcon extends View {
    private final String glyph;
    private final Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);

    NnRailIcon(Context context, String glyph) {
        this(context, glyph, 0xfff3f3f6);
    }

    NnRailIcon(Context context, String glyph, int color) {
        super(context);
        this.glyph = glyph;
        stroke.setColor(color);
        stroke.setStyle(Paint.Style.STROKE);
        stroke.setStrokeWidth(1.65f);
        stroke.setStrokeCap(Paint.Cap.ROUND);
        stroke.setStrokeJoin(Paint.Join.ROUND);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        canvas.save();
        canvas.scale(getWidth() / 24f, getHeight() / 24f);
        switch (glyph) {
            case "controls":
                canvas.drawRoundRect(3, 5, 21, 11, 3, 3, stroke);
                canvas.drawRoundRect(3, 14, 21, 20, 3, 3, stroke);
                canvas.drawPoint(7, 8, stroke);
                canvas.drawPoint(17, 17, stroke);
                break;
            case "keyboard":
                canvas.drawRoundRect(2.5f, 5, 21.5f, 19, 2.5f, 2.5f, stroke);
                for (int y = 9; y <= 13; y += 4) {
                    for (int x = 6; x <= 18; x += 4) canvas.drawPoint(x, y, stroke);
                }
                canvas.drawLine(8, 16, 16, 16, stroke);
                break;
            case "desktop":
            case "displays":
                canvas.drawRoundRect(3, 4, 21, 17, 2, 2, stroke);
                canvas.drawLine(12, 17, 12, 21, stroke);
                canvas.drawLine(8, 21, 16, 21, stroke);
                if (glyph.equals("displays")) {
                    canvas.drawLine(13, 4, 13, 17, stroke);
                } else {
                    canvas.drawPoint(7, 8, stroke);
                    canvas.drawPoint(7, 12, stroke);
                    canvas.drawPoint(10, 8, stroke);
                }
                break;
            case "windows":
                canvas.drawRoundRect(3, 4, 11, 11, 1.8f, 1.8f, stroke);
                canvas.drawRoundRect(13, 4, 21, 11, 1.8f, 1.8f, stroke);
                canvas.drawRoundRect(3, 13, 11, 20, 1.8f, 1.8f, stroke);
                canvas.drawRoundRect(13, 13, 21, 20, 1.8f, 1.8f, stroke);
                break;
            case "eye":
                Path eye = new Path();
                eye.moveTo(2, 12);
                eye.cubicTo(8, 3, 16, 3, 22, 12);
                eye.cubicTo(16, 21, 8, 21, 2, 12);
                canvas.drawPath(eye, stroke);
                canvas.drawCircle(12, 12, 3, stroke);
                break;
            case "rotate":
                canvas.drawRoundRect(4, 4, 11, 19, 1.5f, 1.5f, stroke);
                canvas.drawRoundRect(14, 12, 21, 19, 1.5f, 1.5f, stroke);
                canvas.drawArc(9, 4, 20, 16, -80, 65, false, stroke);
                canvas.drawLine(20, 9, 16, 9, stroke);
                break;
            case "sound":
                Path speaker = new Path();
                speaker.moveTo(3, 9);
                speaker.lineTo(7, 9);
                speaker.lineTo(12, 5);
                speaker.lineTo(12, 19);
                speaker.lineTo(7, 15);
                speaker.lineTo(3, 15);
                speaker.close();
                canvas.drawPath(speaker, stroke);
                canvas.drawArc(12, 6, 21, 18, -64, 128, false, stroke);
                break;
            case "stretch":
                canvas.drawLine(4, 9, 4, 4, stroke);
                canvas.drawLine(4, 4, 9, 4, stroke);
                canvas.drawLine(15, 4, 20, 4, stroke);
                canvas.drawLine(20, 4, 20, 9, stroke);
                canvas.drawLine(4, 15, 4, 20, stroke);
                canvas.drawLine(4, 20, 9, 20, stroke);
                canvas.drawLine(15, 20, 20, 20, stroke);
                canvas.drawLine(20, 20, 20, 15, stroke);
                break;
            case "screenshot":
                canvas.drawRoundRect(3, 6, 21, 19, 2.5f, 2.5f, stroke);
                canvas.drawCircle(12, 12.5f, 3.5f, stroke);
                canvas.drawLine(8, 6, 9.5f, 4, stroke);
                canvas.drawLine(9.5f, 4, 14.5f, 4, stroke);
                canvas.drawLine(14.5f, 4, 16, 6, stroke);
                break;
            case "gamepad":
                canvas.drawRoundRect(2.5f, 7, 21.5f, 17, 5, 5, stroke);
                canvas.drawLine(7.5f, 10, 7.5f, 14, stroke);
                canvas.drawLine(5.5f, 12, 9.5f, 12, stroke);
                canvas.drawPoint(16, 10.5f, stroke);
                canvas.drawPoint(18, 12.5f, stroke);
                break;
            case "shield":
                Path shield = new Path();
                shield.moveTo(12, 3);
                shield.lineTo(19, 6);
                shield.lineTo(19, 11.5f);
                shield.cubicTo(19, 16, 15.5f, 19.5f, 12, 21);
                shield.cubicTo(8.5f, 19.5f, 5, 16, 5, 11.5f);
                shield.lineTo(5, 6);
                shield.close();
                canvas.drawPath(shield, stroke);
                break;
            case "usb":
                canvas.drawRoundRect(7, 8, 17, 17, 2, 2, stroke);
                canvas.drawRoundRect(9, 4, 15, 8, 1, 1, stroke);
                canvas.drawLine(12, 17, 12, 21, stroke);
                break;
            case "shortcuts":
                canvas.drawRoundRect(4, 4, 9, 9, 1.5f, 1.5f, stroke);
                canvas.drawRoundRect(15, 4, 20, 9, 1.5f, 1.5f, stroke);
                canvas.drawRoundRect(4, 15, 9, 20, 1.5f, 1.5f, stroke);
                canvas.drawRoundRect(15, 15, 20, 20, 1.5f, 1.5f, stroke);
                canvas.drawRect(9, 9, 15, 15, stroke);
                break;
            case "exit":
                canvas.drawLine(3, 5, 3, 19, stroke);
                canvas.drawLine(3, 5, 11, 5, stroke);
                canvas.drawLine(3, 19, 11, 19, stroke);
                canvas.drawLine(9, 12, 20, 12, stroke);
                canvas.drawLine(16, 8, 20, 12, stroke);
                canvas.drawLine(20, 12, 16, 16, stroke);
                break;
            default:
                canvas.drawLine(9, 6, 15, 12, stroke);
                canvas.drawLine(15, 12, 9, 18, stroke);
        }
        canvas.restore();
    }
}
