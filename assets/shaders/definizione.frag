#version 460 core
// Filtro «definizione»: scurisce le ombre fra un muscolo e l'altro (contrasto locale, senza aloni sui bordi netti).
#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec2 uSize;       // la imposta il motore quando il filtro è sull'anteprima
uniform float uForza;     // contrasto locale
uniform float uOmbre;     // curva: ombre più scure
uniform float uColore;    // saturazione
uniform float uVignetta;
uniform float uVivo;      // 1 = ImageFilter sull'anteprima (su GLES l'asse y è rovesciato)
uniform sampler2D uFoto;
out vec4 frag;

float luce(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec2 q = uv - 0.5;
#ifdef IMPELLER_TARGET_OPENGLES
  if (uVivo > 0.5) uv.y = 1.0 - uv.y;
#endif
  vec4 px = texture(uFoto, uv);
  vec2 passo = vec2(1.0, uSize.x / uSize.y);
  // luce del punto ammorbidita: così non si accentuano grana, pori e sudore
  float l = luce(px.rgb);
  for (int i = 0; i < 12; i++) {
    float k = float(i);
    float a = k * 2.399963;
    l += luce(texture(uFoto, uv + passo * vec2(cos(a), sin(a)) * sqrt((k + 0.5) / 12.0) * 0.009).rgb);
  }
  l /= 13.0;
  // media dei dintorni, contando poco i punti molto diversi (bordi del corpo, sfondo)
  float somma = l, peso = 1.0;
  for (int i = 0; i < 32; i++) {
    float k = float(i);
    float a = k * 2.399963;
    vec2 d = vec2(cos(a), sin(a)) * sqrt((k + 0.5) / 32.0) * 0.06;
    float s = luce(texture(uFoto, uv + passo * d).rgb);
    float w = exp(-(s - l) * (s - l) * 14.0);
    somma += s * w;
    peso += w;
  }
  float d = l - somma / peso;
  float l0 = luce(px.rgb);
  float n = clamp(l0 + d * uForza * (d < 0.0 ? 1.35 : 0.8), 0.0, 1.0);
  n = mix(n, n * n * (3.0 - 2.0 * n), uOmbre);
  n = pow(n, 1.0 + 0.3 * uOmbre);
  n *= 1.0 - uVignetta * smoothstep(0.25, 0.75, length(q));
  vec3 c = px.rgb * clamp(n / max(l0, 0.02), 0.0, 1.8);
  c = mix(vec3(n), c, uColore);
  frag = vec4(clamp(c, 0.0, 1.0) * px.a, px.a);
}
