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
    float3 world, normal;
    float2 uv;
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

float grain(float2 p)
{
    return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453);
}

float phosphor(texture2d<float> frame, float2 uv)
{
    constexpr sampler beam(filter::linear, address::clamp_to_edge);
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
    float lines =
        .76 - .24 * cos(6.2831853 * row) * saturate(1.0 - .65 * fwidth(row));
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
                              texture2d<float> wood [[texture(1)]])
{
    float3 view = normalize(camera.eye.xyz - s.world);
    float3 n = normalize(s.normal);
    if (dot(n, view) < 0.)
        n = -n;
    if (s.material == 7)
        return float4(tube(s, view, n, frame), 1);
    float3 key = normalize(float3(-.73, -.64, .97));
    float light = .46 + .61 * max(dot(n, key), 0.) + .10 * max(n.z, 0.);
    float spec = pow(max(dot(n, normalize(key + view)), 0.), 32.);
    float noise =
        grain(floor(s.world.xy * 330. + s.world.z * float2(3., 329.))) - .5;
    const float3 palette[] = {float3(.88, .76, .59), float3(.265, .235, .20),
                              float3(.20, .17, .14), float3(.08, .074, .063),
                              float3(.028),          float3(.82, .73, .56),
                              float3(.87, .79, .63)};
    float3 color;
    if (s.material == 8)
    {
        constexpr sampler veneer(filter::linear, address::mirrored_repeat);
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
    return float4(color * light * (1. + .047 * noise) +
                      spec * (s.material == 5 ? .21 : .029),
                  1);
}
