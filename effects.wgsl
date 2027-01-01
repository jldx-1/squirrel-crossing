// Render the original simulation's finite particle pool and interpolated hose stream.
struct Effect {
    @location(0) center:vec4f,
    @location(1) color:vec4f,
    @location(2) info:vec4f,
    @builtin(vertex_index) i:u32
}
struct Particle {
    @builtin(position) clip:vec4f,
    @location(0) uv:vec2f,
    @location(1) color:vec4f,
    @location(2) @interpolate(flat) info:vec3f
}
@vertex fn sprite(v:Effect)->Particle {
    let corner=array<vec2f,6>(vec2f(-1,-1),vec2f(1,-1),vec2f(1,1),vec2f(-1,-1),vec2f(1,1),vec2f(-1,1))[v.i];
    var center=globals.vp*vec4f(v.center.xyz,1.);
    let mist=v.info.x==100. && v.center.w>.012;
    let size=v.center.w*select(1.,.36,mist)/globals.forward.w*vec2f(globals.screen.y/globals.screen.x,1.);
    center.x+=corner.x*size.x;
    center.y+=corner.y*size.y;
    return Particle(center,corner,v.color*vec4f(1.,1.,1.,select(1.,.38,mist)),v.info.xyz);
}
@fragment fn spriteColor(p:Particle)->@location(0) vec4f {
    let kind=i32(p.info.x);
    let r=dot(p.uv,p.uv);
    if r>1. {discard;}
    var tint=p.color;
    if kind==8 || kind==9 || kind==11 || kind==14 || kind==27 {
        let curl=noise(p.uv*2.+p.info.z-vec2f(0.,p.info.y*6.));
        tint=vec4f(mix(tint.rgb,vec3f(6.,2.72,.32),.45*(1.-r)),tint.a*sat(1.-r+curl-.32));
    } else if kind==100 {
        tint=vec4f(tint.rgb+vec3f(.48)*smoothstep(.48,.9,r),tint.a);
    } else if kind==21 || kind==20 || kind==22 {
        tint.a*=noise(p.uv*2.8+p.info.z+p.info.y*.3);
    }
    tint.a*=1.-smoothstep(.2,1.,r);
    return tint;
}