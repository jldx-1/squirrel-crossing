@group(1) @binding(0) var sceneColor:texture_2d<f32>;
@group(1) @binding(1) var sceneDepth:texture_depth_2d;
@group(1) @binding(2) var linearSampler:sampler;

@vertex fn fullscreen(@builtin(vertex_index) i:u32)->@builtin(position) vec4f {
    return vec4f(vec2f(f32((i<<1u)&2u),f32(i&2u))*2.-1.,0.,1.);
}
fn sky(ray:vec3f)->vec3f {
    let sun=sat(dot(ray,globals.sun.xyz));
    let disc=smoothstep(.99991,.99997,sun);
    var c=atmosphere(ray)+globals.radiance.rgb*(disc*7.+.33*pow(sun,480.));
    if ray.y>0. {
        let p=ray.xz/(ray.y+.067)*2.2+globals.eye.w*vec2f(.007,.002);
        let broad=noise(p)+.51*noise(p*2.5)+.26*noise(p*5.9);
        let f=broad+.12*noise(p*13.4)+.055*noise(p*31.);
        let clouds=smoothstep(1.2,1.54,f+globals.radiance.w*.62);
        let highlights=mix(vec3f(.24,.31,.44),vec3f(1.12,1.08,.99),sat(2.07-f*1.27+sun*.29));
        c=mix(c,highlights*(.045+globals.sun.w),clouds*smoothstep(.01,.085,ray.y)*mix(.19,1.,smoothstep(.43,.86,globals.radiance.w)));
    }
    // Low, humid haze at the street horizon, with a softer cloud transition.
    let haze=(1.-smoothstep(.025,.62,ray.y))*.44*globals.sun.w;
    return mix(c,globals.horizon.rgb,haze);
}
fn colorAt(uv:vec2f)->vec3f {
    return textureSampleLevel(sceneColor,linearSampler,uv,0.).rgb;
}
fn luma(c:vec3f)->f32 {return dot(c,vec3f(.21,.72,.07));}
fn perspective(d:f32)->f32 {return .015/(1.-d*(1.-.015/420.));}
fn depthAt(p:vec2i)->f32 {
    return textureLoad(sceneDepth,clamp(p,vec2i(0),vec2i(textureDimensions(sceneDepth))-1),0);
}
fn water(uv:vec2f,ray:vec3f,t:f32,base:vec3f,behind:f32)->vec3f {
    let p=globals.eye.xyz+ray*t;
    let time=globals.eye.w;
    let amount=globals.bottom.w;
    let q=p.xz;
    let flow=q*vec2f(4.,9.)+time*vec2f(.49,-.72);
    let chop=vec2f(noise(flow),noise(flow*1.32+11.))-.5;
    let swell=vec2f(sin(dot(q,vec2f(2.5,3.8))+time*1.85),sin(dot(q,vec2f(-3.7,6.1))-time*1.72));
    let fade=1./(1.+.05*t);
    var ripple=(chop*.34+swell*.09+(vec2f(noise(flow*3.6),noise(flow*4.8))-.5)*(.16*fade))*(amount+.12)*fade;
    if distance(q,globals.player.xz)<3. {
        for(var i=0;i<8;i++){
            let wake=globals.ripples[i];
            if wake.w<=0. {continue;}
            let delta=q-wake.xy;
            let radius=length(delta);
            let crest=radius-wake.z*.68;
            ripple+=delta/max(radius,.001)*cos(crest*68.)*exp(-crest*crest*72.)*.12*wake.w;
        }
    }
    let n=normalize(vec3f(ripple.x,1.,ripple.y));
    let r=reflect(ray,n);
    var reflection=atmosphere(r);
    if globals.effects.y>.5 && r.y>.0 {
        // Project points on the reflected ray, stopping at the first in-bounds crossing.
        var dist=.15;
        for(var i=0;i<12;i++) {
            let hit=globals.vp*vec4f(p+r*dist,1.);
            let coord=(hit.xy/hit.w)*vec2f(.5,-.5)+.5;
            if any(coord<vec2f(0.)) || any(coord>vec2f(1.)) {break;}
            let z=perspective(depthAt(vec2i(coord*vec2f(textureDimensions(sceneDepth)))));
            if z<hit.w {
                var lo=dist/1.54;
                var hi=dist;
                var sampleUV=coord;
                var gap=hit.w-z;
                for(var j=0;j<4;j++) {
                    let mid=(lo+hi)*.5;
                    let probe=globals.vp*vec4f(p+r*mid,1.);
                    let m=(probe.xy/probe.w)*vec2f(.5,-.5)+.5;
                    let diff=probe.w-perspective(depthAt(vec2i(m*vec2f(textureDimensions(sceneDepth)))));
                    if diff>0. {hi=mid;sampleUV=m;gap=diff;} else {lo=mid;}
                }
                let edge=smoothstep(0.,.09,min(sampleUV.y,1.-sampleUV.y));
                let weight=edge*smoothstep(0.,.08,r.y)*(1.-smoothstep(.035,.22,gap/hi));
                reflection=mix(reflection,colorAt(sampleUV),weight*.81);
                break;
            }
            dist*=1.54;
        }
    }
    let absorption=exp(-max(.0,behind)*vec3f(1.16,.56,.37));
    let deep=vec3f(.013,.14,.155)*(.12+globals.sun.w);
    let shallow=mix(deep,mix(base,colorAt(uv+ripple*.036*sat(behind*1.7)),.78),absorption);
    let fresnel=.032+.968*pow(1.-sat(-dot(ray,n)),4.7);
    let sparkle=pow(sat(dot(r,globals.sun.xyz)),650.);
    let beach=smoothstep(.22,.41,distance(globals.player.xz,p.xz));
    let foam=beach*(1.-smoothstep(.02,.21,behind))*.43*smoothstep(.44,.78,noise(flow*1.5));
    let surf=mix(shallow,reflection,fresnel)+globals.radiance.rgb*3.6*sparkle;
    return mix(surf,vec3f(.82)*globals.sun.w,foam);
}
@fragment fn finish(@builtin(position) frag:vec4f)->@location(0) vec4f {
    let uv=frag.xy/globals.screen.xy;
    let dimensions=vec2f(textureDimensions(sceneDepth));
    let pixel=vec2i(uv*dimensions);
    let depth=depthAt(pixel);
    let clip=globals.inv*vec4f(uv*vec2f(2.,-2.)+vec2f(-1.,1.),.5,1.);
    let ray=normalize(clip.xyz-clip.w*globals.eye.xyz);
    let z=perspective(depth);
    let meters=z/max(.01,dot(ray,globals.forward.xyz));
    let level=globals.top.w;
    let waterT=(level-globals.eye.y)/ray.y;
    let underwater=globals.eye.y<level;
    let surface=waterT>0. && waterT<min(meters,280.) && level> -100.;
    var c=colorAt(uv);
    if depth>=1. {c=sky(ray);}
    else {
        let px=1./dimensions;
        let a=colorAt(uv+vec2f(px.x,0));
        let b=colorAt(uv-vec2f(px.x,0));
        let d=colorAt(uv+vec2f(0,px.y));
        let e=colorAt(uv-vec2f(0,px.y));
        let avg=(a+b+d+e)*.25;
        let contrast=abs(luma(c-avg));
        if globals.effects.z>.5 {c=mix(c,avg,.34*smoothstep(.035,.21,contrast));}
        if globals.effects.x>.5 {c+=max(avg-1.2,vec3f(0))*.12;}
        if globals.effects.w>.5 && !surface {
            var ao=0.;
            let radius=clamp(20./z,2.,12.);
            for(var i=0;i<6;i++) {
                let angle=f32(i)*2.39996;
                let q=pixel+vec2i(vec2f(cos(angle),sin(angle))*(radius*(.4+.12*f32(i))));
                let dz=(z-perspective(depthAt(q)))/max(.1,z);
                ao+=smoothstep(.001,.012,dz)*(1.-smoothstep(.025,.14,dz));
            }
            c*=1.-ao*.064;
        }
    }
    if surface && !underwater {c=water(uv,ray,waterT,c,meters-waterT);}
    if underwater {c=mix(vec3f(.009,.095,.106),c,exp(-.48*min(meters,select(25.,waterT,surface))));}
    let weather=globals.horizon.w;
    if weather>=2. {
        let cell=vec2f(frag.x+frag.y*.15,frag.y*.052-globals.eye.w*66.);
        let drops=step(1.-.006*weather,hash(floor(cell*.52)));
        c+=vec3f(.15,.18,.21)*drops;
    }
    c=max(c,vec3f(0))*.94;
    let film=sat(1.-.23*dot(uv-.5,uv-.5));
    let display=c*(2.51*c+.03)/(c*(2.43*c+.59)+.14);
    return vec4f(clamp(display*film,vec3f(0),vec3f(1)),1.);
}