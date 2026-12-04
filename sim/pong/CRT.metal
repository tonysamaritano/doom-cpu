#include <metal_stdlib>
using namespace metal;

struct MeshVertex
{
    packed_float3 position, normal;
    packed_float2 uv;
    uint material;
};
struct Camera
{
    float4x4 projectionView;
    float4 eye;
};
struct Surface
{
    float4 clip [[position]];
    float3 world [[centroid_perspective]], normal [[centroid_perspective]];
    float2 uv [[centroid_perspective]];
    uint material [[flat]];
};

vertex Surface sceneVertex(uint id [[vertex_id]],
                           device const MeshVertex *mesh [[buffer(0)]],
                           constant Camera &camera [[buffer(1)]])
{
    MeshVertex v = mesh[id];
    float4 clip = camera.projectionView * float4(v.position, 1);
    clip.z = (clip.z + clip.w) * .5; // Blender OpenGL clip depth to Metal.
    return {clip, v.position, v.normal, v.uv, v.material};
}

// Project the scanned height tiles in world units so the grain continues
// around the radiused edges of the housing without requiring cabinet UVs.
// Filter height and its gradient at the same footprint. Taking screen-space
// derivatives of a sampled height directly produces visible 2x2 shading quads.
float3 heightAndSlope(texture2d<float> tile, float2 uv)
{
    constexpr sampler detail(filter::linear, mip_filter::linear,
                             address::repeat, max_anisotropy(4));
    float2 size = float2(tile.get_width(), tile.get_height());
    float2 dx = dfdx(uv), dy = dfdy(uv);
    float2 step = max(1. / size, max(abs(dx), abs(dy)));
    auto footprint = gradient2d(dx * 1.25, dy * 1.25);
    float h = tile.sample(detail, uv, footprint).r;
    float2 du = float2(step.x, 0), dv = float2(0, step.y);
    float2 slope = float2(tile.sample(detail, uv + du, footprint).r -
                              tile.sample(detail, uv - du, footprint).r,
                          tile.sample(detail, uv + dv, footprint).r -
                              tile.sample(detail, uv - dv, footprint).r);
    return float3(h - .5, slope / (2. * step));
}

float4 surfaceDetail(texture2d<float> tile, float3 pos, float3 normal,
                     float density)
{
    float2 scale = density / float2(tile.get_width(), tile.get_height());
    float3 w = pow(abs(normal), float3(6));
    w /= max(dot(w, float3(1)), 1e-5f);
    float3 yz = heightAndSlope(tile, pos.yz * scale) * w.x;
    float3 xz = heightAndSlope(tile, pos.xz * scale) * w.y;
    float3 xy = heightAndSlope(tile, pos.xy * scale) * w.z;
    float3 slope =
        float3((xz.y + xy.y) * scale.x, yz.y * scale.x + xy.z * scale.y,
               (yz.z + xz.z) * scale.y);
    return float4(yz.x + xz.x + xy.x, slope);
}

// Isotropic GGX distribution with Smith visibility and Schlick Fresnel.
float highlight(float3 n, float3 v, float3 l, float roughness, float f0)
{
    float3 h = normalize(l + v);
    float nv = max(dot(n, v), .001f), nl = saturate(dot(n, l)),
          nh = saturate(dot(n, h));
    float a2 = pow(roughness, 4.f);
    float d = nh * nh * (a2 - 1.f) + 1.f;
    float visibility =
        .5f / max(.001f, nl * sqrt(nv * nv * (1.f - a2) + a2) +
                             nv * sqrt(nl * nl * (1.f - a2) + a2));
    float fresnel = f0 + (1.f - f0) * pow(1.f - saturate(dot(v, h)), 5.f);
    return nl * a2 * visibility * fresnel / (3.14159f * d * d);
}

float phosphor(texture2d<float> frame, float2 uv)
{
    constexpr sampler beam(filter::linear, mip_filter::linear,
                           address::clamp_to_edge);
    return dot(frame.sample(beam, uv).rgb, float3(.24, .65, .11));
}

float3 tube(Surface s, float3 view, float3 normal, texture2d<float> frame)
{
    // Mesh UVs follow the convex glass. Refract toward a phosphor layer
    // 7 mm beneath it (world dimensions are in decimeters).
    float3 ray = refract(-view, normal, 1.0 / 1.52);
    float2 p = 2.0 * (s.uv - .5) + .009 * ray.xz;
    float2 uv = .5 + .5 * float2(p.x, -p.y) /
                         (float2(.92, .90) * (1.0 - .07 * p.yx * p.yx));
    float2 texel = 1.0 / float2(frame.get_width(), frame.get_height());
    float mask = smoothstep(
        0., 1.,
        min(min(uv.x, 1. - uv.x) / texel.x, min(uv.y, 1. - uv.y) / texel.y));
    float row = uv.y / texel.y;
    float cyclesPerPixel = max(abs(dfdx(row)), abs(dfdy(row)));
    float contrast = 1. - smoothstep(.25, .5, cyclesPerPixel);
    float lines = .76 - .24 * cos(6.2831853 * row) * contrast;
    float signal = pow(phosphor(frame, uv), 1.65);
    float bloom = 0.;
    for (int i = 0; i < 4; ++i)
    {
        float2 d =
            i < 2 ? float2(1.45 * texel.x, 0) : float2(0, 1.45 * texel.y);
        bloom += pow(phosphor(frame, uv + (i % 2 == 0 ? d : -d)), 2.);
    }
    float falloff = 1.0 - .18 * dot(p, p);
    float3 emission = float3(.29, 1., .41) * mask * falloff *
                      (1.26 * signal * lines + .05 * bloom);
    // Specular reflection of a divided window in the outer glass.
    float3 reflected = reflect(-view, normal);
    float distance = (-3.75 - s.world.y) / min(reflected.y, -.001);
    float2 win = (s.world + distance * reflected).xz - float2(-4.65, 3.28);
    float2 pane = 1. - smoothstep(float2(.45, .69), float2(.59, .83), abs(win));
    float mullion = .30 + .70 * smoothstep(.016, .06, abs(win.x)) *
                              smoothstep(.025, .075, abs(abs(win.y) - .25));
    float glint = pane.x * pane.y * mullion;
    return float3(.115, .15, .079) * falloff + emission +
           glint * float3(.28, .32, .22);
}

fragment float4 sceneFragment(Surface s [[stage_in]],
                              constant Camera &camera [[buffer(1)]],
                              texture2d<float> frame [[texture(0)]],
                              texture2d<float> wood [[texture(1)]],
                              texture2d<float> ivory [[texture(2)]],
                              texture2d<float> charcoal [[texture(3)]],
                              texture2d<float> plaster [[texture(4)]],
                              texture2d<float> walnut [[texture(5)]])
{
    float3 view = normalize(camera.eye.xyz - s.world);
    float3 n = normalize(s.normal);
    if (dot(n, view) < 0.)
        n = -n;
    if (s.material == 7)
        return float4(tube(s, view, n, frame), 1);
    float3 key = normalize(float3(-.73, -.64, .97));
    const float roughnesses[] = {.46, .64, .72, .63, .78,
                                 .31, .56, .21, .57, .92};
    float rough = roughnesses[s.material];
    float4 detail = 0;
    float depth = 0;
    if (s.material == 0)
    {
        detail = surfaceDetail(ivory, s.world, n, 157.);
        depth = .015;
    }
    else if (s.material == 1 || s.material == 2)
    {
        detail = surfaceDetail(charcoal, s.world, n, 210.);
        depth = .014;
    }
    else if (s.material == 8)
    {
        float2 uv = float2(s.uv.x, 1. - s.uv.y) * .5;
        // Fold the veneer UVs to preserve the mirrored grain on each board.
        float2 repeat = fract(uv * .5) * 2.;
        float3 sampled = heightAndSlope(walnut, 1. - abs(repeat - 1.));
        detail.x = sampled.x;
        float2 slopes = sampled.yz * sign(1. - repeat);
        float3 tx = cross(dfdy(s.world), n), ty = cross(n, dfdx(s.world));
        float det = dot(dfdx(s.world), tx);
        detail.yzw = (dot(slopes, dfdx(uv)) * tx + dot(slopes, dfdy(uv)) * ty) *
                     (sign(det) / max(abs(det), 1e-9f));
        depth = .008;
    }
    else if (s.material == 9)
    {
        detail = surfaceDetail(plaster, s.world, n, 170.);
        depth = .008;
    }
    float relief = detail.x;
    float3 slope = detail.yzw - n * dot(n, detail.yzw);
    n = normalize(n - depth * slope);
    rough = clamp(rough - relief * .36, .12, .96);
    float light = .46 + .61 * max(dot(n, key), 0.) + .10 * max(n.z, 0.);
    float spec = highlight(n, view, key, rough, s.material == 5 ? .55 : .043);
    const float3 palette[] = {float3(.88, .76, .59), float3(.265, .235, .20),
                              float3(.20, .17, .14), float3(.08, .074, .063),
                              float3(.028),          float3(.82, .73, .56),
                              float3(.87, .79, .63)};
    float3 color;
    if (s.material == 8)
    {
        constexpr sampler veneer(filter::linear, mip_filter::linear,
                                 address::mirrored_repeat);
        color = wood.sample(veneer, float2(s.uv.x, 1. - s.uv.y)).rgb;
        float2 dist =
            max(abs(s.world.xy - float2(.14, .16)) - float2(1.93, 1.01), 0.);
        light *= .46 + .54 * smoothstep(0., .89, length(dist));
    }
    else if (s.material == 9)
    {
        color = float3(.71, .65, .56);
        float window = 1. - smoothstep(-3.5, -1.2, s.world.x + .23 * s.world.z);
        float mullion =
            smoothstep(.01, .12, abs(s.world.z + .32 * s.world.x - 1.35));
        light = .83 + .34 * window * mullion;
    }
    else
    {
        color = palette[min(s.material, 6u)];
    }
    return float4(color * light * (1. + .48 * relief) + spec, 1);
}
