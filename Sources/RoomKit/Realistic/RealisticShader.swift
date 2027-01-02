/// Compiled when the app starts, so that no Metal toolchain is needed to build it.
enum RealisticShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constant int maxQuads = 36;
    constant int maxArms = 4;

    struct Uniforms {
        float2 origin;      // of the view in image pixels
        float2 step;        // image pixels per view pixel
        float2 size;        // of the image
        float4 labelRect;
        float4 light;       // day, night, lamp
        float4 spin;        // cos, sin, label fade, opacity
        float4 exposure;    // factor, grain, unused, unused
        float4 lampTint;
        float4 counts;      // quads, arms, unused, unused
        float4 armWeight;
        float4 armRect[12]; // [arm * 3 + light]
        float4 fades[maxQuads];
        float4 labelH[3];
        float4 quadH[maxQuads * 3];
    };

    struct Vertex { float4 position [[position]]; };

    vertex Vertex roomVertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return { float4(p * float2(2, -2) + float2(-1, 1), 0, 1) };
    }

    static float2 project(constant float4 *h, float2 p) {
        float3 q = float3(p, 1);
        return float2(dot(h[0].xyz, q), dot(h[1].xyz, q)) / dot(h[2].xyz, q);
    }

    static float hash(float2 p) {
        float3 q = fract(float3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }

    fragment float4 roomFragment(
        Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
        array<texture2d<float>, 3> base [[texture(0)]], array<texture2d<float>, 3> gain [[texture(3)]],
        array<texture2d<float>, 12> delta [[texture(6)]], array<texture2d<float>, 12> label [[texture(18)]],
        array<texture2d<float>, maxQuads + 1> art [[texture(30)]],
        array<texture2d<float>, maxQuads + 1> before [[texture(67)]],
        texture3d<float> tone [[texture(104)]]
    ) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        constexpr sampler print(filter::linear, mip_filter::linear, max_anisotropy(8), address::clamp_to_edge);
        constexpr sampler pixel(coord::pixel, filter::linear, address::clamp_to_zero);

        float2 p = u.origin + in.position.xy * u.step;
        float2 uv = p / u.size;

        float2 disc = project(u.labelH, p) - 0.5;
        bool onLabel = length(disc) < 0.56 && all(p > u.labelRect.xy) && all(p < u.labelRect.zw);
        float2 turned = float2(disc.x * u.spin.x + disc.y * u.spin.y, disc.y * u.spin.x - disc.x * u.spin.y) + 0.5;
        float2 tx = dfdx(disc), ty = dfdy(disc);
        float3 printed = 0;
        if (onLabel) {
            float3 a = art[maxQuads].sample(print, turned, gradient2d(tx, ty)).rgb;
            float3 b = before[maxQuads].sample(print, turned, gradient2d(tx, ty)).rgb;
            printed = mix(b, a, u.spin.z);
        } else {
            // Covers and pictures overlap: take the closest one that contains the pixel, else the closest edge.
            int found = -1;
            float2 where = 0;
            float nearest = 0.03;
            for (int i = 0; i < int(u.counts.x); i++) {
                float2 c = project(u.quadH + i * 3, p);
                float2 out = max(abs(c - 0.5) - 0.5, 0);
                float distance = max(out.x, out.y);
                if (distance < nearest) {
                    nearest = distance;
                    found = i;
                    where = c;
                    if (distance == 0) break;
                }
            }
            if (found >= 0) {
                constant float4 *h = u.quadH + found * 3;
                float2 gx = project(h, p + float2(u.step.x, 0)) - where, gy = project(h, p + float2(0, u.step.y)) - where;
                float3 a = art[found].sample(print, where, gradient2d(gx, gy)).rgb;
                float3 b = before[found].sample(print, where, gradient2d(gx, gy)).rgb;
                printed = mix(b, a, u.fades[found].x);
            }
        }
        printed *= 0.86;

        float3 total = 0;
        for (int l = 0; l < 3; l++) {
            if (u.light[l] <= 0) continue;
            float3 c = base[l].sample(smooth, uv).rgb;
            float3 g = onLabel ? float3(0) : gain[l].sample(smooth, uv).rgb;
            for (int a = 0; a < int(u.counts.y); a++) {
                int i = a * 3 + l;
                c += u.armWeight[a] * delta[i].sample(pixel, p - u.armRect[i].xy).rgb;
                if (onLabel) g += u.armWeight[a] * label[i].sample(pixel, p - u.labelRect.xy).rgb;
            }
            float3 lit = max(c, 0) + g * printed;
            total += u.light[l] * (l == 2 ? lit * u.lampTint.rgb : lit);
        }

        total *= u.exposure.x;
        float3 t = saturate((log2(max(total, 1e-6)) + 12) / 20);
        const float n = 48;
        float3 color = tone.sample(smooth, t * (n - 1) / n + 0.5 / n).rgb;
        color += (hash(in.position.xy) - 0.5) * u.exposure.y;
        return float4(color * u.spin.w, u.spin.w);
    }
    """
}
