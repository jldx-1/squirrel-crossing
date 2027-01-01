@group(1) @binding(0) var atlas:texture_2d<f32>;
@group(1) @binding(1) var atlas_sampler:sampler;
struct UiOut{@builtin(position) position:vec4<f32>,@location(0) uv:vec2<f32>,@location(1) color:vec4<f32>};
@vertex fn ui_vertex(@location(0) position:vec2<f32>,@location(1) uv:vec2<f32>,@location(2) color:vec4<f32>)->UiOut{var out:UiOut;out.position=vec4(position/globals.screen.xy*vec2(2.,-2.)+vec2(-1.,1.),0.,1.);out.uv=uv;out.color=color;return out;}
@fragment fn ui_fragment(input:UiOut)->@location(0) vec4<f32>{let p = vec2(input.uv.x + 2.0, input.uv.y);
let distance = length(p);
let aa = max(fwidth(distance), 0.0001);
if input.uv.x < -0.5 {
    return vec4(input.color.rgb, input.color.a * (1.0 - smoothstep(1.0-aa, 1.0, distance)));
}
if input.uv.x >= 1.99 {
    let icon = textureSampleLevel(atlas, atlas_sampler, input.uv - vec2(2.0,0.0), 0.0);
    return icon * input.color;
}
if input.uv.x > 1.0 { return input.color; }
let a = textureSampleLevel(atlas, atlas_sampler, input.uv, 0.0).a;
if a < 0.01 {discard;}
return vec4(input.color.rgb,input.color.a*a);
}
