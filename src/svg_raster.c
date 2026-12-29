#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <plutosvg.h>

/* Rasterizes an SVG file into straight RGBA8 pixels (`target_w * target_h * 4` bytes),
 * preserving aspect ratio and centering inside the target square/rect.
 * `current_color_rgba` is packed as 0xRRGGBBAA and used for SVG `currentColor` (symbolic icons). */
bool ziui_svg_rasterize_file(
    const char *path,
    int32_t target_w,
    int32_t target_h,
    uint32_t current_color_rgba,
    uint8_t *out_rgba
) {
    if (!path || path[0] == '\0' || !out_rgba) return false;
    if (target_w <= 0 || target_h <= 0 || target_w > 512 || target_h > 512) return false;

    plutosvg_document_t *doc = plutosvg_document_load_from_file(path, (float)target_w, (float)target_h);
    if (!doc) return false;

    float doc_w = plutosvg_document_get_width(doc);
    float doc_h = plutosvg_document_get_height(doc);
    if (doc_w <= 0.0f || doc_h <= 0.0f) {
        doc_w = (float)target_w;
        doc_h = (float)target_h;
    }

    plutovg_surface_t *surf = plutovg_surface_create(target_w, target_h);
    if (!surf) {
        plutosvg_document_destroy(doc);
        return false;
    }
    const plutovg_color_t transparent = { 0.0f, 0.0f, 0.0f, 0.0f };
    plutovg_surface_clear(surf, &transparent);

    plutovg_canvas_t *canvas = plutovg_canvas_create(surf);
    if (!canvas) {
        plutovg_surface_destroy(surf);
        plutosvg_document_destroy(doc);
        return false;
    }

    float sx = (float)target_w / doc_w;
    float sy = (float)target_h / doc_h;
    float s = sx < sy ? sx : sy;
    float ox = ((float)target_w - doc_w * s) * 0.5f;
    float oy = ((float)target_h - doc_h * s) * 0.5f;

    plutovg_canvas_translate(canvas, ox, oy);
    plutovg_canvas_scale(canvas, s, s);

    const plutovg_color_t cur_color = {
        (float)((current_color_rgba >> 24) & 0xFF) / 255.0f,
        (float)((current_color_rgba >> 16) & 0xFF) / 255.0f,
        (float)((current_color_rgba >> 8) & 0xFF) / 255.0f,
        (float)(current_color_rgba & 0xFF) / 255.0f,
    };
    bool ok = plutosvg_document_render(doc, NULL, canvas, &cur_color, NULL, NULL);
    if (ok) {
        plutovg_convert_argb_to_rgba(
            out_rgba,
            plutovg_surface_get_data(surf),
            target_w,
            target_h,
            plutovg_surface_get_stride(surf)
        );
    }

    plutovg_canvas_destroy(canvas);
    plutovg_surface_destroy(surf);
    plutosvg_document_destroy(doc);
    return ok;
}
