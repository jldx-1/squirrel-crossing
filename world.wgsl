override masked:bool=false;
@group(1) @binding(6) var turf:texture_2d<f32>;
@group(1) @binding(7) var clearance:texture_2d<f32>;
@group(1) @binding(8) var fieldSampler:sampler;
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
// Growth, meadow clumps and season colors follow the native grass pass.
// Both passes call transform(), so the same contact moves the lit blade and its shadow.
fn grass(v:Vertex,m:mat4x4f,time:f32,p:ptr<function,vec3f>)->vec3f {
    let u=v.joints;
    let w=vec4u(round(v.weights*255.));
    let x=bitcast<f32>(u.x|(u.y<<8u)|(u.z<<16u)|(u.w<<24u));
    let z=bitcast<f32>(w.x|(w.y<<8u)|(w.z<<16u)|(w.w<<24u));
    let anchor=(m*vec4f(x,0.,z,1.)).xyz;
    let root=anchor.xz;
    let tc=(root+vec2f(80.,44.))/vec2f(160.,104.);
    let profile=textureSampleLevel(turf,fieldSampler,tc,0.);
    let dist=textureSampleLevel(clearance,fieldSampler,tc,0.).r*.175-.045;
    let edge=.068+.016*sin(dot(root,vec2f(39.,15.)))+.01*cos(dot(root,vec2f(22.1,-36.7)));
    var cover=smoothstep(.006,edge,dist);
    // Retained blades reach the exact threefold root width of the coarse
    // mesh. Fade the other shoots independently using their stable roots.
    if round(v.normal.w*127.)==45. {
        let t=sat((distance(anchor,globals.eye.xyz)-1.73)/.67);
        if v.tint.w>.5 {
            let blend=t*t*t*(10.+t*(6.*t-15.));
            let offset=(v.pos.xz-vec2f(x,z))*(2.*blend*(1.-sat(v.uv.x)));
            *p+=m[0].xyz*offset.x+m[2].xyz*offset.y;
        } else {
            let rank=.45*hash(floor(root*512.));
            cover*=sqrt(1.-smoothstep(rank,rank+.55,t));
            if cover<=.001 {*p=anchor;return vec3f(0.);}
        }
    }
    let season=array<vec4f,4>(vec4f(.93,1.11,.75,.88),vec4f(.89,1.03,.76,1.04),
        vec4f(1.),vec4f(1.06,.70,.46,.49))[u32(globals.environment.z)];
    let growth=(.93+.28*profile.x+.24*profile.y)*(1.+1.48*profile.w)*season.w;
    let stem=sat(v.uv.x);
    let h=max(v.pos.y,0.)*growth;
    let lag=stem*stem*clamp(h*6.,0.,.65);
    let gust=sin(time*.94-dot(root,vec2f(.096,.057))+.18-lag);
    let swell=.66+.34*sin(time*.48-dot(root,vec2f(.07,.11)));
    let crosswind=sin(time*2.32-dot(root,vec2f(-.87,1.08)));
    let flutter=sin(time*7.2+dot(root,vec2f(16.1,24.6))-lag*2.6)*stem;
    var bend=vec2f(.33,.14)*(.31+.69*gust)*swell+vec2f(-.08,.11)*crosswind+vec2f(.029,-.043)*flutter;
    var press=0.;
    if distance(root,globals.player.xz)<3. && h>0. {
        for(var j=0u;j<12u;j++){
            let paw=globals.paws[j];
            let d=root-paw.xz;
            let d2=dot(d,d);
            if d2<.021025 && paw.w>.001 && abs(anchor.y-paw.y)<.065 {
                let weight=select(paw.w,paw.w*paw.w,j>=4u);
                let r=sqrt(d2);
                press=max(press,(1.-smoothstep(.021,.103,r))*weight);
                bend+=d*inverseSqrt(max(d2,.00012))*(1.-smoothstep(.026,.145,r))*weight*.91;
            }
        }
    }
    let swing=bend*h*(.36+.64*stem);
    let tip=(*p)+vec3f(swing.x,h*(1.-press*.78)-v.pos.y,swing.y);
    *p=mix(anchor,tip,cover);
    let mass=.5+.28*sin(dot(root,vec2f(1.7,.85))+profile.w*3.1)+.22*sin(dot(root,vec2f(.61,-2.2))+profile.x*2.4);
    let dry=smoothstep(.06,.88,.72*mass+profile.z*.52-.22*profile.y);
    let tone=mix(vec3f(.73,.78,1.04),vec3f(1.36,.96,.81),dry);
    return vec3f(.112+.025*profile.z,.218+.065*profile.y,.060+.023*profile.y)*tone*season.rgb;
}
fn canopy(rgb:vec3f,root:vec2f)->vec3f {
    let cell=bitcast<vec2u>(vec2i(round(root*4.)));
    let seed=(cell.x*0x9e3779b9u)^(cell.y*0x85ebca6bu)^(71u*0xc2b2ae35u);
    let mixed=(seed^(seed>>16u))*0x7feb352du;
    let rank=f32((mixed^(mixed>>15u))>>8u)*(1./16777216.);
    let tint=array<vec4f,4>(vec4f(.87,1.27,.43,.77),vec4f(.64,1.11,.30,.86),
        vec4f(1.68,.83,.23,.62),vec4f(1.19,.75,.36,.74))[u32(globals.environment.z)];
    let warm=tint.r>tint.g;
    let variation=select(vec3f(1.),mix(vec3f(.74,1.34,.91),vec3f(1.23,.81,.82),rank),warm);
    let amount=tint.w*select(1.,smoothstep(.04,.75,rank),warm);
    return mix(rgb,dot(rgb,vec3f(.2126,.7152,.0722))*tint.rgb*variation,amount);
}
fn transform(v:Vertex,rigid:bool)->Surface {
    let part=objects[v.id];
    var local=v.pos;
    var n=v.normal.xyz;
    let tag=round(v.normal.w*127.);
    if !rigid && part.info.y>=0. {
        let i=v.joints+u32(part.info.y);
        let k=v.weights/max(dot(v.weights,vec4f(1)),.0001);
        let skin=bones[i.x]*k.x+bones[i.y]*k.y+bones[i.z]*k.z+bones[i.w]*k.w;
        local=(skin*vec4f(local,1)).xyz;
        n=(skin*vec4f(n,0)).xyz;
    }
    let m=part.model;
    var p=(m*vec4f(local,1)).xyz;
    var tint=part.color.rgb;
    if !rigid && part.info.x==13. {
        tint=grass(v,m,globals.eye.w,&p);
    } else if !rigid && part.info.x==12. {
        if tag==16. || tag==17. {tint=canopy(tint,m[3].xz);}
        let phase=globals.eye.w*1.38+dot(p.xz,vec2f(.87,.43));
        let bend=sin(phase)+.48*sin(2.73*phase+.85*p.y);
        p.x+=bend*select(.008,.019,tag==16. || tag==17.);
        p.z+=.005*sin(phase*1.4);
    }
    let basis=mat3x3f(m[0].xyz,m[1].xyz,m[2].xyz);
    let scale=vec3f(dot(basis[0],basis[0]),dot(basis[1],basis[1]),dot(basis[2],basis[2]));
    let normal=normalize(basis*(n/max(scale,vec3f(.0000001))));
    let color=vec4f(v.tint.rgb*v.tint.rgb*tint,part.color.w);
    return Surface(globals.vp*vec4f(p,1),p,normal,v.uv,color,vec4f(part.info.x,tag,part.info.zw),v.pos);
}
@vertex fn scene(v:Vertex)->Surface {return transform(v,false);}
// The same one-sided opaque groups as the native pipeline. Only use these
// for static terrain, trunk meshes and rigid decorations with outward winding.
@vertex fn rigidScene(v:Vertex)->Surface {return transform(v,true);}
@vertex fn rigidShadow(v:Vertex)->@builtin(position) vec4f {
    return globals.sunView*(objects[v.id].model*vec4f(v.pos,1.));
}
@vertex fn occluder(v:Vertex)->@builtin(position) vec4f {
    return globals.vp*(objects[v.id].model*vec4f(v.pos,1.));
}
@vertex fn solidShadow(v:Vertex)->@builtin(position) vec4f {
    return globals.sunView*vec4f(transform(v,false).p,1.);
}
@vertex fn shadow(v:Vertex)->Surface {
    var o=transform(v,false);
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
fn localLighting(p:vec3f,dist:f32,n:vec3f,base:vec3f,lit:vec3f,contactShadow:bool)->vec3f {
    var color=lit;
    for(var i=0;i<i32(globals.player.w);i++) {
        let light=globals.lights[i];
        let d=light.pos.xyz-p;
        let fall=sat(1.-dot(d,d)/max(.001,light.pos.w*light.pos.w));
        if fall>0. {
            let dir=normalize(d);
            var cone=1.;
            if light.params.y>.5 {cone=smoothstep(light.direction.w,light.params.x,dot(-dir,light.direction.xyz));}
            color+=base*light.color.rgb*light.color.w*sat(dot(n,dir))*fall*fall*cone/(.4+dot(d,d));
        }
    }
    if contactShadow && n.y>.28 {
        let foot=globals.player.xyz-p;
        let ellipse=foot.xz/vec2f(.085,.129);
        let contact=exp(-dot(ellipse,ellipse))*(1.-smoothstep(.094,.235,abs(foot.y)));
        color*=1.-contact*.63;
    }
    let fog=1.-exp(-dist*mix(.006,.00195,globals.sun.w));
    color=mix(color,globals.horizon.rgb,fog);
    return color;
}
// Keep the blade path independent of the much larger surface shader. The
// coverage, wind, season and sun visibility are shared with the shadow path.
@fragment fn shadeBlade(s:Surface)->@location(0) vec4f {
    let toEye=globals.eye.xyz-s.p;
    let dist=length(toEye);
    let v=toEye/max(dist,.0001);
    let footprint=max(length(dpdx(s.rest)),length(dpdy(s.rest)));
    let unresolved=smoothstep(5.5,11.,dist)*smoothstep(.55,1.85,max(abs(dpdx(s.uv.y)),abs(dpdy(s.uv.y))));
    var n=normalize(mix(normalize(s.n),vec3f(0.,1.,0.),.20*smoothstep(.0015,.007,footprint)+.15*unresolved));
    if dot(n,v)<0. {n=-n;}
    let shaped=abs(s.info.y-45.5)<=.5;
    let blade=select(smoothstep(.003,.034,s.rest.y),sat(s.uv.x),shaped);
    let tint=mix(vec3f(.58,.66,.56),vec3f(1.07,1.01,.91),smoothstep(0.,.84,blade));
    let rib=1.-smoothstep(.16,.88,abs(s.uv.y));
    let midrib=1.+.075*mix(rib,.52,unresolved);
    let wet=select(0.,1.,globals.horizon.w>0.);
    var base=s.tint.rgb*mix(tint*midrib,vec3f(.86,.90,.69),.34*unresolved)*mix(vec3f(1.),vec3f(.80,.89,.86),wet);
    if globals.zenith.w>.001 {
        base=mix(base,vec3f(.76,.82,.90),smoothstep(.22,.92,n.y)*sat(globals.zenith.w*15.));
    }
    let sun=globals.sun.xyz;
    let nl=dot(n,sun);
    let direct=globals.radiance.rgb*visibility(s.p,n);
    let ambient=mix(globals.bottom.rgb,globals.top.rgb,n.y*.5+.5);
    let transmission=vec3f(.095,.132,.054)*sat(-nl);
    let rootShade=.58+.42*smoothstep(.0,.82,blade);
    var color=base*(ambient*1.13+vec3f(.073,.090,.042)*globals.sun.w+direct*(.295*sat(nl)+transmission));
    let spec=pow(sat(dot(n,normalize(v+sun))),mix(5.,26.,wet));
    color+=direct*sat(nl)*spec*mix(.002,.023,wet);
    return vec4f(localLighting(s.p,dist,n,base,color*rootShade,true),1.);
}
@fragment fn shade(s:Surface,@builtin(front_facing) front:bool)->@location(0) vec4f {
    let tag=i32(s.info.y);
    // The furnishing baker writes the original sub-mesh material into the tag.
    // Only resolve known opaque prop finishes. Glass is a separate draw.
    let finish=tag==9 || tag==11 || tag==27 || tag==35 || tag==23;
    let kind=select(i32(s.info.x),tag,s.info.x==34. && finish);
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
    let sidewalk=kind==3 && tag==8;
    let lacquer=kind==9 || kind==11 || kind==27 || kind==35;
    let wet=max(select(0.,1.,globals.horizon.w>0.),select(0.,1.-smoothstep(.025,.27,s.p.y-globals.top.w),sand||rock));
    let axes=abs(cross(dpdx(s.rest),dpdy(s.rest)));
    let uvSpan=fwidth(s.uv);
    var uv=s.uv;
    if island && !plant {
        uv=mix(s.rest.xz,vec2f(s.rest.x+s.rest.z,s.rest.y),1.-smoothstep(.35,.78,abs(n.y)))*select(1.4,.64,rock);
    } else if asphalt {uv=s.p.xz*select(2.5,.8,globals.screen.w>.5);}
    else if sidewalk {
        // Include height around the vertical curb. The lane coordinate alone
        // is constant along that axis and would turn aggregate into stripes.
        uv=vec2f(s.uv.y,s.uv.x+s.p.y)*1.5;
    } else if lacquer {
        uv=s.rest.xz;
        if axes.x>max(axes.y,axes.z) {uv=s.rest.zy;}
        else if axes.z>axes.y {uv=s.rest.xy;}
        uv*=select(10.,22.,kind==9);
    }
    else if kind==1 && tag==47 {
        let p=s.p.xz;
        uv=p*1.16+.24*vec2f(sin(dot(p,vec2f(.83,.55))),sin(dot(p,vec2f(-.37,.92))));
    }
    let dx=dpdx(uv);let dy=dpdy(uv);
    let dp1=dpdx(s.p);let dp2=dpdy(s.p);
    let width=max(length(dp1),length(dp2));
    let layer=select(select(0,select(1,2,tag==5),bark),select(3,4,tag==17),leaf);
    var base=s.tint.rgb;
    var rough=select(.79,.32,kind==9 || kind==11 || kind==35);
    if sidewalk {rough=.85;}
    if asphalt {rough=.93;}
    var grainHeight=.5;
    var metal=select(.0,.72,kind==11 || kind==27);
    var slope=vec2f(0.);
    if masked && leaf && globals.screen.w<.5 && leafAlpha(s,dx,dy)<.44 {discard;}
    if (leaf || bark || asphalt) && globals.screen.w>.5 {
        let coord=select(uv,clamp(uv,vec2f(.002),vec2f(.998)),leaf);
        let surface=textureSampleGrad(properties,repeatTex,coord,layer,dx,dy);
        if masked && leaf && surface.a<.44 {discard;}
        let photo=textureSampleGrad(photos,repeatTex,coord,layer,dx,dy);
        let avg=textureSampleLevel(photos,repeatTex,vec2f(.5),layer,10.).rgb;
        base*=clamp(photo.rgb/max(avg,vec3f(.005)),vec3f(.38),vec3f(2.1));
        rough=select(photo.a,mix(rough,photo.a,.64),asphalt);
        grainHeight=surface.r;
        slope=(surface.gb*2.-1.)*select(.64,.36,leaf);
    } else if !glass && !plant {
        var index=select(20,0,asphalt);
        if fur {index=7;} else if kind==33 {index=17;} else if kind==9 {index=21;} else if kind==35 {index=22;}
        else if kind==18 {index=19;} else if kind==1 {index=13;} else if bark {index=select(11,12,tag==5);}
        else if kind==23 {index=18;} else if kind==49 {index=16;}
        let pigment=textureSampleGrad(detail,repeatTex,uv,index,dx,dy);
        let reliefData=textureSampleGrad(relief,repeatTex,uv,index,dx,dy);
        grainHeight=pigment.r;
        // The authored coat has no pigment in this layer. Most procedural layers
        // carry height in R and tangent normal XY in GB, not an RGB photograph.
        if fur {
            if tag==0 {slope=(pigment.gb*2.-1.)*.32;}
        } else if kind==1 && tag==47 {
            let cover=textureSampleLevel(turf,fieldSampler,(s.p.xz+vec2f(80.,44.))/vec2f(160.,104.),0.);
            let soil=(1.-smoothstep(.18,.83,cover.x))*(.49+.26*cover.z);
            let soilDetail=textureSampleGrad(detail,repeatTex,s.p.xz*1.5,1,dp1.xz*1.5,dp2.xz*1.5);
            let damp=max(cover.y*.45,wet*.88);
            let thatch=vec3f(.153,.142,.067)*(.65+.55*pigment.r)*(1.-.29*damp);
            let dirt=vec3f(.133,.089,.045)*(.64+.58*soilDetail.r)*(1.-.36*damp);
            let season=array<vec3f,4>(vec3f(.93,1.11,.75),vec3f(.89,1.03,.76),vec3f(1.),vec3f(1.06,.70,.46))[u32(globals.environment.z)];
            base*=min(pigment.rgb*vec3f(6.,5.45,11.)+vec3f(.44,.47,.30),vec3f(1.9))*season;
            base=mix(mix(base,thatch,cover.z*(.22+.38*(1.-cover.x))),dirt,soil);
            base*=.74+.26*reliefData.r;
            base*=1.-.22*cover.x*(.57+.43*(1.-reliefData.r));
            rough=.93-reliefData.r*.17;
            slope=(vec2f(reliefData.g,pigment.a)*2.-1.)*.29;
        } else if bark || kind==1 {
            let avg=textureSampleLevel(detail,repeatTex,vec2f(.5),index,8.).rgb;
            base*=clamp(pigment.rgb/max(avg,vec3f(.04)),vec3f(.56),vec3f(1.58));
            slope=(select(reliefData.gb,vec2f(reliefData.g,pigment.a),kind==1)*2.-1.)*.32;
        } else {
            let avg=textureSampleLevel(detail,repeatTex,vec2f(.5),index,8.).r;
            base*=clamp(1.+(pigment.r-avg)*.54,.68,1.39)*(.88+.12*reliefData.g);
            slope=(pigment.gb*2.-1.)*select(.16,.46,rock || sand || sidewalk || asphalt);
            if kind==9 {slope*=.625;}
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
    if sidewalk {
        let joint=abs(fract(s.uv.y*.5+.5)-.5)*2.;
        let span=max(.0001,uvSpan.y);
        let seam=sat((min(.0035,joint+.5*span)-max(-.0035,joint-.5*span))/span);
        let reliefAO=(1.-smoothstep(.001,.014,joint))*(1.-smoothstep(.012,.055,span));
        let aggregate=textureSampleGrad(detail,repeatTex,uv*7.3,20,dx*7.3,dy*7.3);
        let resolved=1.-smoothstep(.001,.008,width);
        base*=vec3f(.86,.84,.80)*(1.-.36*seam)*(1.-.18*reliefAO)*(.79+grainHeight*.37);
        base*=1.+(aggregate.r-.5)*resolved*.48;
        slope+=(aggregate.gb*2.-1.)*resolved*.13;
    }
    if asphalt {
        // Use the actual strip coordinates across bends and integrate the
        // painted area over the pixel footprint, including grazing views.
        let lane=abs(s.uv.x);
        let along=s.uv.y;
        let widthUV=max(uvSpan,vec2f(.001));
        let mark=vec2f(lane,abs(fract(along/5.)-.5)*5.);
        let radius=vec2f(.042,1.10)-.007*grainHeight;
        let cov=clamp((min(radius,mark+.5*widthUV)-max(-radius,mark-.5*widthUV))/widthUV,vec2f(0.),vec2f(1.));
        let paint=cov.x*cov.y*(1.-.76*smoothstep(.51,.74,grainHeight))*smoothstep(.8,.98,n.y);
        let wheel=1.-smoothstep(.10,.37,abs(abs(lane-1.55)-.74));
        let age=.5+.5*sin(along*.93+s.uv.x*.78+.85*sin(along*.33));
        base*=(.95+.09*age)*(1.-wheel*.12)*(1.-.36*wet);
        base=mix(base,vec3f(.77,.48,.071)*(.8+.36*grainHeight),paint);
        rough=mix(rough-.075*wheel,.63,paint);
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
    let soilSpec=select(1.,mix(.075,.85,wet),kind==1);
    color+=direct*fresnel*spec*nl*soilSpec/(4.*max(nl,.28)*max(nv,.24));
    if plant {color+=base*(.16*direct*sat(-dot(n,l))+.11*globals.sun.w);}
    if fur {
        let rim=pow(1.-nv,3.)*pow(sat(dot(v,-l)),3.);
        color+=direct*(base+.025)*(.46*rim+.066);
        color+=base*globals.sun.w*(.29+.15*nv);
        if tag==1 {color+=vec3f(.45)*pow(sat(dot(n,normalize(v+vec3f(.3,.6,.1)))),74.);}
    }
    if lacquer {
        let r=reflect(-v,n);
        let reflected=mix(globals.bottom.rgb*.64,atmosphere(r),smoothstep(-.18,.15,r.y));
        let f0=mix(vec3f(.044),base,metal);
        let coat=f0+(1.-f0)*pow(1.-nv,5.);
        if kind==9 {
            // A cooler sky reflection over the dielectric clear coat.
            let horizonBand=exp(-abs(r.y-.055)*10.);
            color=color*.84+reflected*(.032+.075*horizonBand)*(.2+.8*shadeFactor);
        }
        let fresnelWeight=coat*(1.-rough*.55);
        color=mix(color,reflected,fresnelWeight);
    }
    if glass {color=mix(color,atmosphere(reflect(-v,n)),.42+pow(1.-nv,3.)*.58);}
    if kind==14 || kind==15 || kind==16 || kind==29 || kind==39 || kind==45 {
        color+=base*mix(2.4,.2,globals.sun.w);
    }
    if kind==37 && s.info.w<128. && s.tint.a>=1. {
        color=textureSampleLevel(broadcast,repeatTex,clamp(uv,vec2f(.001),vec2f(.999)),i32(s.tint.a)-1,0.).rgb*1.35;
    }
    color=localLighting(s.p,dist,n,base,color,!fur);
    return vec4f(color,select(1.,.23+.46*pow(1.-nv,3.),glass));
}
