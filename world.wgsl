struct Part {model:mat4x4f, color:vec4f, info:vec4f}
@group(0) @binding(1) var<storage,read> objects:array<Part>;
@group(0) @binding(2) var<storage,read> bones:array<mat4x4f>;
@group(1) @binding(0) var repeatTex:sampler;
@group(1) @binding(1) var detail:texture_2d_array<f32>;
@group(1) @binding(2) var relief:texture_2d_array<f32>;
@group(1) @binding(3) var photos:texture_2d_array<f32>;
@group(1) @binding(4) var properties:texture_2d_array<f32>;
@group(1) @binding(5) var broadcast:texture_2d_array<f32>;
@group(2) @binding(0) var sunMap:texture_depth_2d;
@group(2) @binding(1) var compare:sampler_comparison;

struct Vertex {
    @location(0) pos:vec3f,
    @location(1) normal:vec4f,
    @location(2) tint:vec4f,
    @location(3) uv:vec2f,
    @location(4) joints:vec4u,
    @location(5) weights:vec4f,
    @builtin(instance_index) id:u32
}
struct Surface {
    @builtin(position) clip:vec4f,
    @location(0) p:vec3f,
    @location(1) n:vec3f,
    @location(2) uv:vec2f,
    @location(3) tint:vec4f,
    @location(4) @interpolate(flat) info:vec4f,
    @location(5) rest:vec3f
}
fn transform(v:Vertex)->Surface {
    let part=objects[v.id];
    var local=v.pos;
    var n=v.normal.xyz;
    let tag=round(v.normal.w*127.);
    if part.info.y>=0. {
        let i=v.joints+u32(part.info.y);
        let k=v.weights/max(dot(v.weights,vec4f(1)),.0001);
        let skin=bones[i.x]*k.x+bones[i.y]*k.y+bones[i.z]*k.z+bones[i.w]*k.w;
        local=(skin*vec4f(local,1)).xyz;
        n=(skin*vec4f(n,0)).xyz;
    }
    let m=part.model;
    var p=(m*vec4f(local,1)).xyz;
    if part.info.x==12. || part.info.x==13. {
        let phase=globals.eye.w*1.38+dot(p.xz,vec2f(.87,.43));
        let bend=sin(phase)+.48*sin(2.73*phase+.85*p.y);
        p.x+=bend*select(.008,.019,tag==16. || tag==17.);
        p.z+=.005*sin(phase*1.4);
    }
    let basis=mat3x3f(m[0].xyz,m[1].xyz,m[2].xyz);
    let scale=vec3f(dot(basis[0],basis[0]),dot(basis[1],basis[1]),dot(basis[2],basis[2]));
    let normal=normalize(basis*(n/max(scale,vec3f(.0000001))));
    let color=vec4f(v.tint.rgb*v.tint.rgb*part.color.rgb,part.color.w);
    return Surface(globals.vp*vec4f(p,1),p,normal,v.uv,color,vec4f(part.info.x,tag,part.info.zw),v.pos);
}
@vertex fn scene(v:Vertex)->Surface {return transform(v);}
@vertex fn shadow(v:Vertex)->Surface {
    var o=transform(v);
    o.clip=globals.sunView*vec4f(o.p,1);
    return o;
}
fn isLeaf(s:Surface)->bool {
    let tag=s.info.y;
    return s.info.x==12. && (tag==16. || tag==17. || tag==22.);
}
fn leafAlpha(s:Surface,dx:vec2f,dy:vec2f)->f32 {
    let layer=select(3,4,s.info.y==17.);
    let coord=clamp(s.uv,vec2f(.002),vec2f(.998));
    if globals.screen.w<.5 {
        let k=abs(coord-.5);
        return select(0.,1.,length(k*vec2f(1.15,1.))<.50+.045*sin(k.y*36.));
    }
    return textureSampleGrad(properties,repeatTex,coord,layer,dx,dy).a;
}
@fragment fn shadowMask(s:Surface) {
    let dx=dpdx(s.uv);let dy=dpdy(s.uv);
    if isLeaf(s) && leafAlpha(s,dx,dy)<.44 {discard;}
}
fn visibility(p:vec3f,n:vec3f)->f32 {
    let shadowPos=globals.sunView*vec4f(p+n*.009,1.);
    let uv=shadowPos.xy*vec2f(.5,-.5)+.5;
    let edge=max(abs(shadowPos.x),abs(shadowPos.y));
    if edge>=1. {return 1.;}
    let depth=shadowPos.z-.00009;
    let d=vec2f(.42)/vec2f(textureDimensions(sunMap));
    let lit=textureSampleCompareLevel(sunMap,compare,uv+d,depth)
        +textureSampleCompareLevel(sunMap,compare,uv-d,depth)
        +textureSampleCompareLevel(sunMap,compare,uv+vec2f(-d.x,d.y),depth)
        +textureSampleCompareLevel(sunMap,compare,uv+vec2f(d.x,-d.y),depth);
    return mix(lit*.25,1.,smoothstep(.82,1.,edge));
}
@fragment fn shade(s:Surface,@builtin(front_facing) front:bool)->@location(0) vec4f {
    let kind=i32(s.info.x);
    let tag=i32(s.info.y);
    var n=normalize(s.n);
    let toEye=globals.eye.xyz-s.p;
    let dist=length(toEye);
    let v=toEye/max(.0001,dist);
    if dot(n,v)<0. {n=-n;}
    let l=globals.sun.xyz;
    let h=normalize(v+l);
    let leaf=isLeaf(s);
    let plant=kind==12 || kind==13 || kind==43;
    let glass=kind==10 || kind==26 || kind==22;
    let fur=kind==8;
    let island=s.info.z>=546.;
    let rock=s.info.z==547. || s.info.z==548.;
    let sand=s.info.z==546.;
    let bark=kind==5;
    let asphalt=kind==2;
    let wet=max(select(0.,1.,globals.horizon.w>0.),select(0.,1.-smoothstep(.025,.27,s.p.y-globals.top.w),sand||rock));
    var uv=s.uv;
    if island && !plant {
        uv=mix(s.rest.xz,vec2f(s.rest.x+s.rest.z,s.rest.y),1.-smoothstep(.35,.78,abs(n.y)))*select(1.4,.64,rock);
    } else if asphalt {uv=s.p.xz*.32;}
    let dx=dpdx(uv);let dy=dpdy(uv);
    let dp1=dpdx(s.p);let dp2=dpdy(s.p);
    let width=max(length(dp1),length(dp2));
    let layer=select(select(0,select(1,2,tag==5),bark),select(3,4,tag==17),leaf);
    var base=s.tint.rgb;
    var rough=select(.79,.32,kind==9 || kind==11 || kind==35);
    var metal=select(.0,.72,kind==11 || kind==27);
    var slope=vec2f(0.);
    if leaf && leafAlpha(s,dx,dy)<.44 {discard;}
    if (leaf || bark || asphalt) && globals.screen.w>.5 {
        let coord=select(uv,clamp(uv,vec2f(.002),vec2f(.998)),leaf);
        let photo=textureSampleGrad(photos,repeatTex,coord,layer,dx,dy);
        let surface=textureSampleGrad(properties,repeatTex,coord,layer,dx,dy);
        let avg=textureSampleLevel(photos,repeatTex,vec2f(.5),layer,10.).rgb;
        base*=clamp(photo.rgb/max(avg,vec3f(.005)),vec3f(.38),vec3f(2.1));
        rough=photo.a;
        slope=(surface.gb*2.-1.)*select(.64,.36,leaf);
    } else if !glass && !plant {
        var index=20;
        if fur {index=7;} else if kind==33 {index=17;} else if kind==9 {index=21;}
        else if kind==18 {index=19;} else if kind==1 {index=13;} else if bark {index=select(11,12,tag==5);}
        else if kind==23 {index=18;} else if kind==49 {index=16;}
        let pigment=textureSampleGrad(detail,repeatTex,uv,index,dx,dy);
        let reliefData=textureSampleGrad(relief,repeatTex,uv,index,dx,dy);
        // The authored coat has no pigment in this layer. Most procedural layers
        // carry height in R and tangent normal XY in GB, not an RGB photograph.
        if fur {
            if tag==0 {slope=(pigment.gb*2.-1.)*.32;}
        } else if bark || kind==1 {
            let avg=textureSampleLevel(detail,repeatTex,vec2f(.5),index,8.).rgb;
            base*=clamp(pigment.rgb/max(avg,vec3f(.04)),vec3f(.56),vec3f(1.58));
            slope=(select(reliefData.gb,vec2f(reliefData.g,pigment.a),kind==1)*2.-1.)*.32;
        } else {
            let avg=textureSampleLevel(detail,repeatTex,vec2f(.5),index,8.).r;
            base*=clamp(1.+(pigment.r-avg)*.54,.68,1.39)*(.88+.12*reliefData.g);
            slope=(pigment.gb*2.-1.)*select(.16,.46,rock || sand);
        }
    }
    if island && !plant {
        let q=(s.rest.xz+vec2f(.61,1.73)*s.rest.y);
        let fine=1.-smoothstep(.004,.044,width);
        let strata=noise(q*6.1)*.28+noise(q*18.5)*.19;
        let grain=noise(q*129.);
        base*=.79+strata+fine*(grain-.5)*.25;
        if rock {
            let seam=smoothstep(.4,.78,noise(q*2.)*.8+.3*noise(q*18.));
            base*=mix(vec3f(.83,.78,.72),vec3f(1.32,1.25,1.17),seam);
        }
        slope+=fine*(vec2f(grain,noise(q*127.+6.))-.5)*.23;
        base*=1.-.32*wet;
    }
    if !plant && !fur {rough=mix(rough,.21,wet*.85);}
    if globals.environment.w<.5 {slope=vec2f(0.);}
    let tangent=dp1*dy.y-dp2*dx.y;
    if dot(tangent,tangent)>1e-18 {
        let t=normalize(tangent)*sign(dx.x*dy.y-dx.y*dy.x);
        n=normalize(n+t*slope.x+cross(n,t)*slope.y);
    }
    if globals.zenith.w>.001 && !fur && !glass {
        let snow=smoothstep(.22,.92,n.y)*sat(globals.zenith.w*15.);
        base=mix(base,vec3f(.76,.82,.90),snow);
    }
    if plant {
        if globals.environment.z==2. {base*=vec3f(1.55,.78,.47);}
        if globals.environment.z==3. {base*=vec3f(.81,.86,.87);}
    }
    if fur && (tag==1 || tag==3) {rough=.18;}
    let nl=sat(dot(n,l));
    let nv=sat(dot(n,v));
    let nh=sat(dot(n,h));
    let a=max(.003,rough*rough*rough*rough);
    let denom=nh*nh*(a-1.)+1.;
    let spec=a/(3.14159*denom*denom+.00001);
    let reflectance=mix(vec3f(select(.034,.016,fur)),base,metal);
    let fresnel=reflectance+(1.-reflectance)*pow(1.-sat(dot(v,h)),5.);
    let ambient=mix(globals.bottom.rgb,globals.top.rgb,n.y*.5+.5);
    let shadeFactor=visibility(s.p,n);
    let direct=globals.radiance.rgb*shadeFactor;
    let bounce=vec3f(.09,.063,.04)*globals.sun.w;
    var color=base*(ambient*1.38+bounce+direct*(.3183*nl)*(1.-metal));
    color+=direct*fresnel*spec*nl/(4.*max(nl,.28)*max(nv,.24));
    if plant {color+=base*(.16*direct*sat(-dot(n,l))+.11*globals.sun.w);}
    if fur {
        let rim=pow(1.-nv,3.)*pow(sat(dot(v,-l)),3.);
        color+=direct*(base+.025)*(.46*rim+.066);
        color+=base*globals.sun.w*(.29+.15*nv);
        if tag==1 {color+=vec3f(.45)*pow(sat(dot(n,normalize(v+vec3f(.3,.6,.1)))),74.);}
    }
    if glass {color=mix(color,atmosphere(reflect(-v,n)),.42+pow(1.-nv,3.)*.58);}
    if kind==14 || kind==15 || kind==16 || kind==29 || kind==39 || kind==45 {
        color+=base*mix(2.4,.2,globals.sun.w);
    }
    if kind==37 && s.info.w<128. && s.tint.a>=1. {
        color=textureSampleLevel(broadcast,repeatTex,clamp(uv,vec2f(.001),vec2f(.999)),i32(s.tint.a)-1,0.).rgb*1.35;
    }
    for(var i=0;i<i32(globals.player.w);i++) {
        let light=globals.lights[i];
        let d=light.pos.xyz-s.p;
        let fall=sat(1.-dot(d,d)/max(.001,light.pos.w*light.pos.w));
        if fall>0. {
            let dir=normalize(d);
            var cone=1.;
            if light.params.y>.5 {cone=smoothstep(light.direction.w,light.params.x,dot(-dir,light.direction.xyz));}
            color+=base*light.color.rgb*light.color.w*sat(dot(n,dir))*fall*fall*cone/(.4+dot(d,d));
        }
    }
    if !fur && n.y>.28 {
        let foot=globals.player.xyz-s.p;
        let ellipse=foot.xz/vec2f(.085,.129);
        let contact=exp(-dot(ellipse,ellipse))*(1.-smoothstep(.094,.235,abs(foot.y)));
        color*=1.-contact*.63;
    }
    let fog=1.-exp(-dist*mix(.006,.0027,globals.sun.w));
    color=mix(color,globals.horizon.rgb,fog);
    return vec4f(color,select(1.,.23+.46*pow(1.-nv,3.),glass));
}
