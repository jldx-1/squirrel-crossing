// A current-frame depth hierarchy. No temporal lag when a car or a door moves.
// All 8x8 pixels must occlude the nearest point on the conservative object box.
struct Item {model:mat4x4f, color:vec4f, info:vec4f}
struct Batch { first:u32, count:u32, mesh:u32, indices:u32 }
struct Bounds {center:vec4f, halfSize:vec4f}
struct Args {indices:u32, count:atomic<u32>, offset:u32, base:i32, first:u32}
@group(0) @binding(1) var depth:texture_depth_2d;
@group(0) @binding(2) var<storage,read_write> tiles:array<f32>;
@group(0) @binding(3) var<storage,read> groups:array<Batch>;
@group(0) @binding(4) var<storage,read> boxes:array<Bounds>;
@group(0) @binding(5) var<storage,read> parts:array<Item>;
@group(0) @binding(6) var<storage,read_write> args:array<Args>;
@group(0) @binding(7) var<storage,read_write> output:array<Item>;
@group(0) @binding(8) var<storage,read_write> casters:array<Item>;

var<workgroup> tile:array<f32,64>;
@compute @workgroup_size(8,8)
fn reduce(@builtin(global_invocation_id) global:vec3u,@builtin(local_invocation_index) lane:u32,
          @builtin(workgroup_id) block:vec3u,@builtin(num_workgroups) count:vec3u) {
    let p=min(global.xy,textureDimensions(depth)-1u);
    tile[lane]=textureLoad(depth,p,0);
    workgroupBarrier();
    // Horizontal rows followed by one vertical reduction.
    if lane<8u {
        let i=lane*8u;
        let a=max(max(tile[i],tile[i+1u]),max(tile[i+2u],tile[i+3u]));
        let b=max(max(tile[i+4u],tile[i+5u]),max(tile[i+6u],tile[i+7u]));
        tile[i]=max(a,b);
    }
    workgroupBarrier();
    if lane==0u {
        let a=max(max(tile[0],tile[8]),max(tile[16],tile[24]));
        let b=max(max(tile[32],tile[40]),max(tile[48],tile[56]));
        tiles[block.y*count.x+block.x]=max(a,b);
    }
}

fn needed(center:vec3f,ext:vec3f)->bool {
    let c=globals.vp*vec4f(center,1.);
    let e=abs(globals.vp[0])*ext.x+abs(globals.vp[1])*ext.y+abs(globals.vp[2])*ext.z;
    if c.w+e.w<=.012 || any(abs(c.xy)>c.w+e.w+e.xy) {return false;}
    if c.w-e.w<=.016 {return true;}
    // Project all eight corners. Use a padded rectangle to include raster edge rules.
    let x=globals.vp[0]*ext.x;
    let y=globals.vp[1]*ext.y;
    let z=globals.vp[2]*ext.z;
    var lo=vec2f(1.);
    var hi=vec2f(-1.);
    for(var j=0u;j<8u;j++){
        let p=c+select(-x,x,(j&1u)!=0u)+select(-y,y,(j&2u)!=0u)+select(-z,z,(j&4u)!=0u);
        let uv=p.xy/p.w*vec2f(.5,-.5)+.5;
        lo=min(lo,uv);hi=max(hi,uv);
    }
    let size=textureDimensions(depth);
    let a=vec2u(max(lo*vec2f(size)-1.,vec2f(0.)))/8u;
    let b=min(vec2u(max(hi*vec2f(size)+1.,vec2f(0.))),size-1u)/8u;
    if any(a>b) {return false;}
    if (b.x-a.x+1u)*(b.y-a.y+1u)>768u {return true;}
    let nearest=420./(420.-.015)*(1.-.015/(c.w-e.w))-.00000048;
    let stride=(size.x+7u)/8u;
    for(var row=a.y;row<=b.y;row++){
        for(var col=a.x;col<=b.x;col++){
            if tiles[row*stride+col]>=nearest {return true;}
        }
    }
    return false;
}
@compute @workgroup_size(64)
fn cull(@builtin(workgroup_id) index:vec3u,@builtin(local_invocation_index) lane:u32){
    let g=groups[index.x];
    let shape=boxes[g.mesh];
    for(var i=lane;i<g.count;i+=64u){
        let part=parts[g.first+i];
        let m=part.model;
        let center=(m*vec4f(shape.center.xyz,1.)).xyz;
        var halfExtent=abs(m[0].xyz)*shape.halfSize.x+abs(m[1].xyz)*shape.halfSize.y+abs(m[2].xyz)*shape.halfSize.z;
        // A conservative envelope for all wind, growth and paw deformation.
        if part.info.x==13. {halfExtent+=vec3f(.46,.53,.46);}
        if part.info.x==12. {halfExtent+=vec3f(.08);}
        let sun=globals.sunView;
        let s=sun*vec4f(center,1.);
        let t=abs(sun[0])*halfExtent.x+abs(sun[1])*halfExtent.y+abs(sun[2])*halfExtent.z;
        if all(abs(s.xy)<=t.xy+1.001) {
            let slot=atomicAdd(&args[index.x*2u+1u].count,1u);
            casters[g.first+slot]=part;
        }
        if needed(center,halfExtent){
            let slot=atomicAdd(&args[index.x*2u].count,1u);
            output[g.first+slot]=part;
        }
    }
}