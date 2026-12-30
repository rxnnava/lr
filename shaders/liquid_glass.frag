#version 460 core
#include <flutter/runtime_effect.glsl>

// Athena liquid glass backdrop filter.
//
// The slab is crystal clear by default (u_blur = 0): the backdrop behind the
// glass is passed through unfrosted and magnified gently around the slab's
// centre like a lens, while a refracting rim of even thickness follows the
// whole outline and drags the image just outside it towards the edge. The rim
// is split into colour: red, green and blue sample slightly different bend
// distances (a real chromatic fringe on any edge passing behind the glass),
// and a quiet prismatic glow runs along the refracting band - green on the lit
// (top-left) edge, purple on the opposite (bottom-right) edge - so the glass
// still reads as glass over a flat, dark background. A fine white inner rim
// finishes the slab. A non-zero u_blur adds a light golden-angle frost for
// surfaces that want one. Backdrop colours can be saturated (u_saturate) so
// they bleed through the glass richly, and a smooth value-noise turbulence
// gently wobbles the rim normal (u_turbulence) so the refracting band ripples
// organically like hand-formed glass instead of bending in perfectly straight
// lines.
//
// Uniform layout required by ImageFilter.shader:
//   floats 0-1 : u_size       (vec2, set by the engine to the input size)
//   float 2    : u_radius     corner radius, physical pixels
//   float 3    : u_blur       backdrop blur sigma, physical pixels; 0 = clear
//   float 4    : u_refract    refraction strength, physical pixels; the rim
//                             band is 2.6x this wide, capped at half the
//                             slab's thickness
//   float 5    : u_dispersion 0..1 chromatic split of the rim refraction
//   float 6    : u_rim        strength of the white inner rim line
//   float 7    : u_prism      strength of the green / purple prismatic glow
//   float 8    : u_zoom       magnification of the backdrop (>= 1; 1 = none)
//   float 9    : u_saturate   backdrop colour saturation (1 = unchanged, 1.8 = +80%)
//   float 10   : u_turbulence 0..1 organic wobble of the refracting rim
//   float 11   : u_rainbow    0..1 spectral hairline on the outline; 0 = off
//   sampler 0  : u_texture_input (set by the engine to the backdrop)
uniform vec2 u_size;
uniform float u_radius;
uniform float u_blur;
uniform float u_refract;
uniform float u_dispersion;
uniform float u_rim;
uniform float u_prism;
uniform float u_zoom;
uniform float u_saturate;
uniform float u_turbulence;
uniform float u_rainbow;

uniform sampler2D u_texture_input;

out vec4 frag_color;

// Direction the light comes from (top-left), in the same y-down space as p.
const vec2 kLightDir = vec2(-0.55, -0.83);

// A full spectral wheel: t in 0..1 maps to red, yellow, green, cyan, blue,
// violet and back to red, like white light split through a drop of water.
vec3 spectrum(float t) {
  vec3 k = vec3(0.0, 2.0 / 3.0, 1.0 / 3.0);
  return clamp(abs(fract(vec3(t) + k) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
}

// Samples the backdrop at a position given in top-left pixel coordinates.
vec4 samplePx(vec2 p) {
  vec2 uv = p / u_size;
#ifdef IMPELLER_TARGET_OPENGLES
  // Impeller's GLES backend renders the bound texture upside down.
  uv.y = 1.0 - uv.y;
#endif
  return texture(u_texture_input, clamp(uv, vec2(0.0), vec2(1.0)));
}

// Signed distance to a rounded box centred on the origin; negative inside.
float sdRoundBox(vec2 p, vec2 halfSize, float r) {
  vec2 q = abs(p) - halfSize + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

// Smooth 2D value noise in 0..1 (quintic interpolation, so the refraction
// wobble it drives has no visible kinks).
float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float vnoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  float a = hash21(i);
  float b = hash21(i + vec2(1.0, 0.0));
  float c = hash21(i + vec2(0.0, 1.0));
  float d = hash21(i + vec2(1.0, 1.0));
  return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Two octaves of value noise: the turbulence field that bends the glass rim.
float turbulence(vec2 p) {
  return vnoise(p) * 0.65 + vnoise(p * 2.07 + vec2(19.7, 7.3)) * 0.35;
}

// Backdrop colour at pixel position [p]. With u_blur at zero this is a single,
// untouched sample - the glass is completely clear. Otherwise a small
// golden-angle spiral of taps adds a light frost.
vec3 backdrop(vec2 p) {
  float sigma = u_blur;
  vec3 acc = samplePx(p).rgb;
  if (sigma <= 0.3) return acc;
  float wsum = 1.0;
  const int N = 12;
  float tight = 0.85 * sigma;
  for (int i = 0; i < N; i++) {
    float fi = float(i);
    float r = sqrt((fi + 0.5) / float(N)) * 2.0 * sigma;
    float a = fi * 2.39996323 + 0.7;
    vec2 d = vec2(cos(a), sin(a)) * r;
    float w = exp(-0.5 * r * r / (tight * tight));
    acc += samplePx(p + d).rgb * w;
    wsum += w;
  }
  return acc / wsum;
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 halfSize = 0.5 * u_size;
  vec2 c = p - halfSize;
  float rad = min(u_radius, min(halfSize.x, halfSize.y));
  float d = sdRoundBox(c, halfSize, rad); // < 0 inside, 0 on the outline

  // Gradient of the signed distance: points outwards from the glass.
  float e = 1.0;
  vec2 n = normalize(vec2(
    sdRoundBox(c + vec2(e, 0.0), halfSize, rad) - sdRoundBox(c - vec2(e, 0.0), halfSize, rad),
    sdRoundBox(c + vec2(0.0, e), halfSize, rad) - sdRoundBox(c - vec2(0.0, e), halfSize, rad)
  ) + vec2(1e-6));

  float depth = max(-d, 0.0);
  float ref = max(u_refract, 1.0);
  // Refracting rim: one even band that follows the whole outline. Its width
  // is capped at half the slab's thickness, so on thin slabs (pills, chips,
  // buttons) the band fades out before the centre line instead of reaching
  // across to the opposite edge, and every side of the outline bends its own
  // rim the same way.
  float band = min(ref * 2.6, 0.5 * min(halfSize.x, halfSize.y));
  float u = clamp(depth / max(band, 1.0), 0.0, 1.0);
  float inv = 1.0 - u;
  float bend = inv * inv;

  // Organic rim turbulence: perturb the outward normal with smooth noise so
  // the bend (and with it the refraction and prism tint) ripples gently along
  // the edge. The wobble peaks at the outline and fades with the bend towards
  // the inside of the band.
  float turbAmt = clamp(u_turbulence, 0.0, 1.0);
  if (turbAmt > 0.001) {
    vec2 np = c * 0.03;
    float tx = turbulence(np + vec2(3.1, 7.7)) - 0.5;
    float ty = turbulence(np + vec2(11.3, 1.9)) - 0.5;
    n = normalize(n + vec2(tx, ty) * (turbAmt * 1.1 * inv));
  }

  // Magnification: the view through the slab is zoomed around its centre, so
  // whatever sits behind the glass appears enlarged, like a magnifying lens.
  float zoom = max(u_zoom, 1.0);
  vec2 base = halfSize + c / zoom;

  // Rim refraction: samples the backdrop from just inside the rim band, so the
  // image near the outline is pulled outwards towards the edge. The pull is
  // capped by the band itself, so it always stays on this side of the rim and
  // can never jump across the slab to the far edge.
  vec2 off = -n * bend * band * 0.42;

  // Chromatic dispersion: red bends the least, blue the most, so edges passing
  // behind the rim split into a coloured fringe.
  float split = u_dispersion * bend;
  vec3 col;
  if (split > 0.004) {
    col.r = backdrop(base + off * (1.0 - 0.60 * split)).r;
    col.g = backdrop(base + off * (1.0 + 0.08 * split)).g;
    col.b = backdrop(base + off * (1.0 + 0.85 * split)).b;
  } else {
    col = backdrop(base + off);
  }

  // Backdrop saturation (CSS saturate(180%) equivalent): bleed the colours
  // behind the glass through more richly before the prism rim is mixed in.
  float sat = max(u_saturate, 0.0);
  if (abs(sat - 1.0) > 0.001) {
    float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
    col = max(mix(vec3(luma), col, sat), vec3(0.0));
  }

  // Prismatic rim: colour is bent differently on the two sides of the slab.
  // The lit edge glows green, the opposite edge purple. Over bright backdrop
  // pixels the tint is multiplied into them; over dark ones the glow is added,
  // so the green / purple rim shows on any background, including pure black.
  float lit = clamp(dot(n, kLightDir), -1.0, 1.0); // +1 top-left, -1 bottom-right
  vec3 green = vec3(0.10, 1.00, 0.48);
  vec3 purple = vec3(0.60, 0.26, 1.00);
  vec3 prismTint = mix(purple, green, clamp(0.5 + 0.5 * lit, 0.0, 1.0));
  float glow = bend * bend * u_prism;
  float lum = dot(col, vec3(0.299, 0.587, 0.114));
  col = mix(col + prismTint * glow * 0.92, col * (1.0 + prismTint * 2.2 * glow), clamp(lum * 1.6, 0.0, 1.0));

  // Spectral fringe: opt-in and deliberately tiny. Only a hairline right on
  // the outline carries split colour (the hue turning once around the rim);
  // it never fills the rim band or tints the body of the glass.
  float rainbowAmt = clamp(u_rainbow, 0.0, 1.0);
  if (rainbowAmt > 0.001) {
    float ang = atan(c.y, c.x) / 6.2831853 + 0.5;
    float fringe = pow(bend, 5.0) * rainbowAmt;
    col += spectrum(ang) * fringe * 0.16;
  }

  // Fine white inner rim line, stronger on the lit side, and a soft darkening
  // on the opposite edge so the slab reads as a solid piece of glass.
  float line = 1.0 - smoothstep(0.0, 2.4, depth);
  float shade = clamp(-lit, 0.0, 1.0);
  col += vec3(1.0, 0.985, 1.0) * line * (0.14 + 0.46 * max(lit, 0.0)) * u_rim;
  col *= 1.0 - 0.22 * shade * bend;

  frag_color = vec4(clamp(col, 0.0, 1.0), 1.0);
}
