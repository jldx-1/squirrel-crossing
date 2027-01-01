// Matches Session::frame. All scene lighting is linear, conversion to display space is last.
struct Light {
    pos: vec4f,
    color: vec4f,
    direction: vec4f,
    params: vec4f
}
struct Scene {
    vp: mat4x4f,
    inv: mat4x4f,
    sunView: mat4x4f,
    eye: vec4f,
    sun: vec4f,
    radiance: vec4f,
    top: vec4f,
    bottom: vec4f,
    zenith: vec4f,
    horizon: vec4f,
    screen: vec4f,
    player: vec4f,
    effects: vec4f,
    environment: vec4f,
    forward: vec4f,
    lights: array<Light,16>,
    ripples: array<vec4f,8>,
    paws: array<vec4f,12>
}
@group(0) @binding(0) var<uniform> globals: Scene;
fn sat(v:f32)->f32 {return clamp(v,0.,1.);}
fn hash(st:vec2f)->f32 {
    var v=fract(st.xyx*vec3f(.1031,.1030,.0973));
    v+=dot(v,v.yzx+33.33);
    return fract((v.x+v.y)*v.z);
}
fn noise(v:vec2f)->f32 {
    let p=floor(v);
    var k=fract(v);
    k=k*k*(3.-2.*k);
    return mix(mix(hash(p),hash(p+vec2f(1,0)),k.x),
        mix(hash(p+vec2f(0,1)),hash(p+vec2f(1)),k.x),k.y);
}
fn atmosphere(dir:vec3f)->vec3f {
    let horizon=pow(sat(1.-abs(dir.y)),3.8);
    let halo=pow(sat(dot(dir,globals.sun.xyz)),12.);
    return mix(globals.zenith.rgb,globals.horizon.rgb,horizon)+globals.radiance.rgb*halo*.085;
}
