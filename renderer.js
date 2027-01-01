// WebGPU stays on the main thread. Rust owns the scene, not the canvas or GPU resources.
const blend = {
  color: {srcFactor:'src-alpha', dstFactor:'one-minus-src-alpha'},
  alpha: {srcFactor:'one', dstFactor:'one-minus-src-alpha'}
}
const attribute = (shaderLocation,offset,format)=>({shaderLocation,offset,format})
const vertex = [{arrayStride:32,attributes:[
  attribute(0,0,'float32x3'),attribute(1,12,'snorm8x4'),attribute(2,16,'unorm8x4'),
  attribute(3,20,'float16x2'),attribute(4,24,'uint8x4'),attribute(5,28,'unorm8x4')
]}]
const uiVertex = [{arrayStride:32,attributes:[
  attribute(0,0,'float32x2'),attribute(1,8,'float32x2'),attribute(2,16,'float32x4')
]}]
const depthState = {format:'depth32float',depthWriteEnabled:true,depthCompare:'less-equal'}
const B = GPUBufferUsage
const T = GPUTextureUsage
const V = GPUShaderStage.VERTEX, F = GPUShaderStage.FRAGMENT, C = GPUShaderStage.COMPUTE
const texture = (binding,dimension='2d',sampleType='float')=>({
  binding,visibility:F,texture:{viewDimension:dimension,sampleType}
})
const sampler = (binding,type='filtering')=>({binding,visibility:F,sampler:{type}})
const bindBuffer = (binding,type='read-only-storage',visibility=V)=>({binding,visibility,buffer:{type}})
const shader = async name=>{
  const response=await fetch(new URL(name+'.wgsl?v=ec7c595022ee',import.meta.url))
  if(!response.ok) throw Error('Could not load '+name+' shader')
  return response.text()
}

export class Renderer {
  constructor(device,canvas,assets,load) {
    this.device=device
    this.canvas=canvas
    this.context=canvas.getContext('webgpu')
    const format=navigator.gpu.getPreferredCanvasFormat()
    // Blend the game's linear HUD colors against the scene in linear light.
    this.format=format+'-srgb'
    this.context.configure({device,format,viewFormats:[this.format],alphaMode:'opaque'})
    this.assets=assets
    this.load=load
    this.files=new Map()
    this.resident=new Set()
    this.pending=new Map()
    this.tvTime=-1
  }
  async start() {
    const d=this.device
    const layout=(...entries)=>d.createBindGroupLayout({entries})
    const group=(layout,...resources)=>d.createBindGroup({
      layout,entries:resources.map((resource,binding)=>({binding,resource}))
    })
    const buffer=(size,usage)=>d.createBuffer({size,usage:usage|B.COPY_DST})
    this.global=buffer(432*4,B.UNIFORM)
    this.lighting=new Float32Array(352)
    this.visibility=d.features.has('indirect-first-instance')
    const field=(w,h,format)=>d.createTexture({size:[w,h],format,usage:T.COPY_DST|T.TEXTURE_BINDING})
    this.turf=field(320,208,'rgba8unorm')
    this.clearance=field(5120,3328,'r8unorm')
    this.sprites=buffer(48*32768,B.VERTEX)
    this.objects=buffer(96*131072,B.STORAGE)
    this.bones=buffer(64*65536,B.STORAGE)
    this.hud=buffer(16*1024*1024,B.VERTEX)
    this.shadow=d.createTexture({size:[2048,2048],format:'depth32float',usage:T.RENDER_ATTACHMENT|T.TEXTURE_BINDING})
    this.shadowView=this.shadow.createView()
    this.tv=d.createTexture({size:[320,180,7],format:'rgba8unorm-srgb',usage:T.COPY_DST|T.TEXTURE_BINDING})
    const repeat=d.createSampler({addressModeU:'repeat',addressModeV:'repeat',magFilter:'linear',minFilter:'linear',mipmapFilter:'linear'})
    const linear=d.createSampler({magFilter:'linear',minFilter:'linear'})
    const world=layout(bindBuffer(0,'uniform',F|V),bindBuffer(1),bindBuffer(2))
    const mats=layout(sampler(0),...[1,2,3,4,5].map(i=>texture(i,'2d-array')),
      {...texture(6),visibility:V|F},{...texture(7),visibility:V},{...sampler(8),visibility:V|F})
    const shadow=layout(texture(0,'2d','depth'),sampler(1,'comparison'))
    const post=layout(texture(0),texture(1,'2d','depth'),sampler(2))
    const overlay=layout(texture(0),sampler(1))
    this.group=group(world,{buffer:this.global},{buffer:this.objects},{buffer:this.bones})
    this.light=group(shadow,this.shadowView,d.createSampler({compare:'less-equal',minFilter:'linear',magFilter:'linear'}))
    if(this.visibility){
      const compBuffer=(binding,writable=false)=>bindBuffer(binding,writable?'storage':'read-only-storage',C)
      this.cullLayout=layout(bindBuffer(0,'uniform',C),{...texture(1,'2d','depth'),visibility:C},
        compBuffer(2,true),compBuffer(3),compBuffer(4),compBuffer(5),compBuffer(6,true),compBuffer(7,true),compBuffer(8,true))
      const capacity=this.assets.meshes.length*2
      this.work=new Uint32Array(capacity*4)
      this.draws=new Uint32Array(capacity*10)
      this.batchMap=new Int32Array(capacity)
      this.commands=buffer(this.draws.byteLength,B.INDIRECT|B.STORAGE)
      this.batchData=buffer(this.work.byteLength,B.STORAGE)
      const bounds=new Float32Array(this.assets.meshes.length*8)
      this.assets.meshes.forEach((m,i)=>{
        bounds.set(m[4],i*8)
        bounds.set(m[6]||[m[5],m[5],m[5]],i*8+4)
      })
      this.bounds=buffer(bounds.byteLength,B.STORAGE)
      d.queue.writeBuffer(this.bounds,0,bounds)
      this.surfaces=buffer(this.objects.size,B.STORAGE)
      this.casters=buffer(this.objects.size,B.STORAGE)
      const worldGroup=buf=>group(world,{buffer:this.global},{buffer:buf},{buffer:this.bones})
      this.reduced=worldGroup(this.surfaces)
      this.sunCasters=worldGroup(this.casters)
    }
    this.resize=(w,h)=>{
      if(this.main?.width===w && this.main?.height===h)return
      this.main?.destroy()
      this.depth?.destroy()
      const target=format=>d.createTexture({size:[w,h],format,usage:T.RENDER_ATTACHMENT|T.TEXTURE_BINDING})
      this.main=target('rgba16float')
      this.depth=target('depth32float')
      this.colorView=this.main.createView()
      this.depthView=this.depth.createView()
      this.post=group(post,this.colorView,this.depthView,linear)
      if(this.visibility){
        this.tiles?.destroy()
        this.tiles=buffer(Math.ceil(w/8)*Math.ceil(h/8)*4,B.STORAGE)
        this.visibilityGroup=group(this.cullLayout,{buffer:this.global},this.depthView,
          ...[this.tiles,this.batchData,this.bounds,this.objects,this.commands,this.surfaces,this.casters].map(buffer=>({buffer})))
      }
    }
    const [common,worldCode,coastCode,uiCode,fxCode]=await Promise.all(['common','world','coast','ui','effects'].map(shader))
    const compile=async(code,label)=>{
      const m=d.createShaderModule({code:common+'\n'+code,label})
      const errors=(await m.getCompilationInfo()).messages.filter(v=>v.type==='error')
      if(errors.length) throw Error(label+': '+errors.map(e=>e.lineNum+' '+e.message).join('\n'))
      return m
    }
    const [scene,coast,ui,fx]=await Promise.all([compile(worldCode,'world'),compile(coastCode,'coast'),compile(uiCode,'ui'),compile(fxCode,'effects')])
    if(this.visibility){
      const module=await compile(await shader('visibility'),'visibility')
      const layout=d.createPipelineLayout({bindGroupLayouts:[this.cullLayout]})
      const compute=entryPoint=>d.createComputePipelineAsync({layout,compute:{module,entryPoint}})
      ;[this.reduce,this.cull]=await Promise.all([compute('reduce'),compute('cull')])
    }
    const pipe=(module,vs,fs,layouts,buffers,targets,depthStencil,constants={},cullMode='none')=>d.createRenderPipelineAsync({
      label:fs||vs, layout:d.createPipelineLayout({bindGroupLayouts:layouts}),
      vertex:{module,entryPoint:vs,buffers},fragment:fs?{module,entryPoint:fs,targets,constants}:undefined,
      primitive:{topology:'triangle-list',cullMode},depthStencil
    })
    const color={format:'rgba16float'}
    const pipelines=Promise.all([
      pipe(scene,'shadow','shadowMask',[world,mats],vertex,[],{...depthState,depthBias:2,depthBiasSlopeScale:1.25}),
      pipe(scene,'solidShadow',null,[world,mats],vertex,[],{...depthState,depthBias:2,depthBiasSlopeScale:1.25}),
      pipe(scene,'rigidShadow',null,[world,mats],vertex,[],{...depthState,depthBias:2,depthBiasSlopeScale:1.25},{},'back'),
      pipe(scene,'rigidScene','shade',[world,mats,shadow],vertex,[color],depthState,{},'back'),
      pipe(scene,'occluder',null,[world],vertex,[],depthState),
      pipe(scene,'scene','shade',[world,mats,shadow],vertex,[color],depthState,{masked:true}),
      pipe(scene,'scene','shade',[world,mats,shadow],vertex,[color],depthState),
      pipe(scene,'scene','shadeBlade',[world,mats,shadow],vertex,[color],depthState),
      pipe(scene,'scene','shade',[world,mats,shadow],vertex,[{...color,blend}],{...depthState,depthWriteEnabled:false}),
      pipe(coast,'fullscreen','finish',[world,post],[],[{format:this.format}]),
      pipe(fx,'sprite','spriteColor',[world],[{arrayStride:48,stepMode:'instance',attributes:[
        attribute(0,0,'float32x4'),attribute(1,16,'float32x4'),attribute(2,32,'float32x4')
      ]}],[{...color,blend}],{...depthState,depthWriteEnabled:false}),
      pipe(ui,'ui_vertex','ui_fragment',[world,overlay],uiVertex,[{format:this.format,blend}])
    ])
    const a=this.assets
    const maps=async(key,width,height,layers=1,format='rgba8unorm')=>{
      const bytes=await this.load(key)
      const mipLevelCount=layers===1?1:1+Math.log2(width)
      const tex=d.createTexture({label:key,size:[width,height,layers],mipLevelCount,format,usage:T.COPY_DST|T.TEXTURE_BINDING})
      let offset=0
      for(let mipLevel=0;mipLevel<mipLevelCount;mipLevel++){
        const w=width>>mipLevel,h=height>>mipLevel
        d.queue.writeTexture({texture:tex,mipLevel},bytes,{offset,bytesPerRow:w*4,rowsPerImage:h},[w,h,layers])
        offset+=w*h*layers*4
      }
      if(offset!==bytes.length)throw Error('Invalid mip chain for '+key)
      return tex.createView()
    }
    const [atlas,built,relief,scans,scalars,ready]=await Promise.all([
      maps('atlas',...a.atlas),
      maps('built-color',a.tex,a.tex,a.layers),maps('built-data',a.tex,a.tex,a.layers),
      maps('scans-color',a.library,a.library,a.scans,'rgba8unorm-srgb'),maps('scans-data',a.library,a.library,a.scans),
      pipelines
    ])
    this.materials=group(mats,repeat,built,relief,scans,scalars,this.tv.createView(),this.turf.createView(),this.clearance.createView(),linear)
    this.overlay=group(overlay,atlas,linear)
    ;[this.cast,this.solidCast,this.rigidCast,this.rigid,this.prepass,this.leaves,this.opaque,this.blades,this.glass,this.finish,this.fx,this.ui]=ready
  }
  async loadFile(id,collision){
    if(this.resident.has(id))return
    if(this.pending.has(id))return this.pending.get(id)
    const task=this.load('mesh'+id).then(bytes=>{
      const gpu=this.device.createBuffer({label:'mesh'+id,size:bytes.byteLength,usage:B.COPY_DST|B.INDEX|B.VERTEX})
      this.device.queue.writeBuffer(gpu,0,bytes)
      this.files.set(id,gpu)
      if(collision)collision(bytes,id)
      this.resident.add(id)
      this.pending.delete(id)
    })
    this.pending.set(id,task)
    return task
  }
  visible(e) {
    const batches=new Uint32Array(e.memory.buffer,e.data(5),e.data(6)*4)
    const files=new Set()
    for(let i=0;i<batches.length;i+=4)files.add(this.assets.meshes[batches[i]][0])
    return [...files].filter(i=>!this.resident.has(i))
  }
  draw(e) {
    const {device:d,canvas}=this
    const uniforms=this.lighting
    uniforms.set(new Float32Array(e.memory.buffer,e.data(0),352))
    // A sphere can illuminate the view only if it intersects all four
    // side half-spaces and the eye half-space. Account for projection scale.
    const sx=Math.hypot(uniforms[0],uniforms[4],uniforms[8],1)
    const sy=Math.hypot(uniforms[1],uniforms[5],uniforms[9],1)
    let lights=0
    for(let i=0;i<uniforms[83];i++){
      const k=96+16*i
      const distance=(uniforms[k]-uniforms[48])*uniforms[92]+(uniforms[k+1]-uniforms[49])*uniforms[93]+
        (uniforms[k+2]-uniforms[50])*uniforms[94]
      const r=uniforms[k+3]+.001
      const x=uniforms[k],y=uniforms[k+1],z=uniforms[k+2]
      if(distance < -r ||
        Math.abs(x*uniforms[0]+y*uniforms[4]+z*uniforms[8]+uniforms[12])>distance+sx*r ||
        Math.abs(x*uniforms[1]+y*uniforms[5]+z*uniforms[9]+uniforms[13])>distance+sy*r)continue
      if(lights!==i)uniforms.copyWithin(96+16*lights,k,k+16)
      lights++
    }
    uniforms[83]=lights
    const scale=uniforms[78]
    this.resize(Math.max(1,Math.round(canvas.width*scale)),Math.max(1,Math.round(canvas.height*scale)))
    const write=(dst,at,length)=>{
      if(length>dst.size)throw Error('Scene exceeded its buffer capacity')
      if(length)d.queue.writeBuffer(dst,0,e.memory.buffer,e.data(at),length)
    }
    d.queue.writeBuffer(this.global,0,uniforms)
    d.queue.writeBuffer(this.global,384*4,e.memory.buffer,e.data(14),48*4)
    const map=e.data(10)
    if(this.map!==map){
      this.map=map
      if(!map){
        const upload=(texture,key,w,h,channels)=>{
          if(e.data(key+1)!==w*h)throw Error('Unexpected terrain field size')
          d.queue.writeTexture({texture},new Uint8Array(e.memory.buffer,e.data(key),w*h*channels),{bytesPerRow:w*channels},[w,h])
        }
        upload(this.turf,15,320,208,4)
        upload(this.clearance,17,5120,3328,1)
      }
    }
    d.queue.writeBuffer(this.global,352*4,e.memory.buffer,e.data(13),32*4)
    const effects=e.data(12)
    write(this.sprites,11,effects*48)
    write(this.objects,1,e.data(2)*96)
    write(this.bones,3,e.data(4)*64)
    write(this.hud,7,e.data(8)*32)
    const count=e.data(6)
    let batches=new Uint32Array(e.memory.buffer,e.data(5),count*4)
    const tvFrame=Math.floor(uniforms[51]*15)
    if(tvFrame!==this.tvTime && !e.data(10)){
      this.tvTime=tvFrame
      const parts=new Float32Array(e.memory.buffer,e.data(1),e.data(2)*24)
      const channels=new Set()
      for(let i=0;i<parts.length;i+=24){
        if(parts[i+20]!==37||parts[i+23]>=128)continue
        const channel=Math.round(parts[i+19])-1
        if(channel>=0&&channel<7)channels.add(channel)
      }
      for(const channel of channels){
        const ptr=e.television(channel)
        if(ptr)d.queue.writeTexture({texture:this.tv,origin:[0,0,channel]},new Uint8Array(e.memory.buffer,ptr,320*180*4),{bytesPerRow:1280},[320,180])
      }
      batches=new Uint32Array(e.memory.buffer,e.data(5),count*4)
    }
    const parts=new Float32Array(e.memory.buffer,e.data(1),e.data(2)*24)
    const light=uniforms.subarray(32,48)
    function reachesShadow(center,radius,first,length) {
      const [cx,cy,cz]=center
      for(let k=first*24;k<(first+length)*24;k+=24){
        if(parts[k+21]>=0)return true
        const x=parts[k]*cx+parts[k+4]*cy+parts[k+8]*cz+parts[k+12]
        const y=parts[k+1]*cx+parts[k+5]*cy+parts[k+9]*cz+parts[k+13]
        const z=parts[k+2]*cx+parts[k+6]*cy+parts[k+10]*cz+parts[k+14]
        const bound=radius/16*Math.sqrt(
          parts[k]**2+parts[k+1]**2+parts[k+2]**2+parts[k+4]**2+parts[k+5]**2+
          parts[k+6]**2+parts[k+8]**2+parts[k+9]**2+parts[k+10]**2)
        const u=x*light[0]+y*light[4]+z*light[8]+light[12]
        const v=x*light[1]+y*light[5]+z*light[9]+light[13]
        if(Math.max(Math.abs(u),Math.abs(v))<=1.01+bound+(parts[k+20]===13 ? .064 : 0))return true
      }
      return false
    }
    const encoder=d.createCommandEncoder()
    const indirect=this.visibility && !map && count<=this.batchMap.length
    // As in select_rigid_detail, a rigid dent grid and the shared box
    // have the same faces, normals and UVs. The web pass has no dent warp.
    const meshFor=id=>this.assets.meshes[id===7 ? 0 : id]
    const streamed=mesh=>{
      let m=meshFor(mesh)
      if(!this.files.has(m[0])){
        if(mesh===2)m=this.assets.meshes[62]
        else if(mesh>=387 && mesh<405){
          const first=mesh-(mesh-387)%3
          m=this.assets.meshes.slice(first,first+3).find(item=>this.files.has(item[0]))||m
        }
      }
      return m
    }
    const setMesh=(pass,m)=>{
      const [file,offset,n,indices]=m
      const gpu=this.files.get(file)
      if(!gpu||!n||!indices)return false
      pass.setVertexBuffer(0,gpu,offset,n*32)
      pass.setIndexBuffer(gpu,'uint32',offset+n*32,indices*4)
      return true
    }
    if(indirect){
      const pre=encoder.beginRenderPass({label:'Opaque depth',colorAttachments:[],
        depthStencilAttachment:{view:this.depthView,depthLoadOp:'clear',depthStoreOp:'store',depthClearValue:1}})
      pre.setPipeline(this.prepass)
      pre.setBindGroup(0,this.group)
      let size=0
      for(let j=0;j<batches.length;j+=4){
        this.batchMap[j/4]=-1
        if(batches[j+3])continue
        const id=batches[j],first=batches[j+1],length=batches[j+2],m=meshFor(id)
        if(!m[3]||!this.files.has(m[0])||parts[first*24+21]>=0)continue
        // Same vertex math as the color pass. Never use a masked or moving
        // surface to occlude another object before its coverage is known.
        if((id===0 || id===4 || id===7 || id===69 || id===137 || id===405) && parts[first*24+20]!==12){
          if(setMesh(pre,m))pre.drawIndexed(m[3],length,0,0,first)
        }
        if(m[3]*length<6000)continue
        const a=size*4,k=size*10
        this.batchMap[j/4]=size++
        this.work[a]=first;this.work[a+1]=length;this.work[a+2]=id;this.work[a+3]=m[3]
        this.draws[k]=this.draws[k+5]=m[3]
        this.draws[k+4]=this.draws[k+9]=first
      }
      pre.end()
      if(size){
        d.queue.writeBuffer(this.batchData,0,this.work,0,size*4)
        d.queue.writeBuffer(this.commands,0,this.draws,0,size*10)
        const compute=encoder.beginComputePass({label:'Camera and sun visibility'})
        compute.setBindGroup(0,this.visibilityGroup)
        compute.setPipeline(this.reduce)
        compute.dispatchWorkgroups(Math.ceil(this.main.width/8),Math.ceil(this.main.height/8))
        compute.setPipeline(this.cull)
        compute.dispatchWorkgroups(size)
        compute.end()
      }
    }
    const geometry=(shadow)=>{
      const pass=encoder.beginRenderPass({
        colorAttachments:shadow?[]:[{view:this.colorView,loadOp:'clear',storeOp:'store',clearValue:[.17,.31,.51,1]}],
        depthStencilAttachment:{view:shadow?this.shadowView:this.depthView,depthLoadOp:indirect&&!shadow?'load':'clear',depthStoreOp:'store',depthClearValue:1}
      })
      let active=shadow?this.solidCast:this.opaque,compact=false
      pass.setPipeline(active)
      pass.setBindGroup(0,this.group)
      pass.setBindGroup(1,this.materials)
      if(!shadow)pass.setBindGroup(2,this.light)
      for(let j=0;j<batches.length;j+=4){
        const glass=batches[j+3]!==0
        if(shadow&&glass)break
        const id=batches[j],first=batches[j+1],m=streamed(id)
        if(shadow && !indirect && m[3]*batches[j+2]>30000 &&
          !reachesShadow(m[4],m[5],first,batches[j+2]))continue
        if(!setMesh(pass,m))continue
        const masked=parts[first*24+20]===12
        const rigid=!glass && !map && !masked && parts[first*24+21]<0 &&
          (id===139 || id===140 || (id>=369 && id<387) || id===515 || (id>=271 && id<=273))
        const pipeline=rigid?(shadow?this.rigidCast:this.rigid):
          shadow?(masked?this.cast:this.solidCast):glass?this.glass:
          masked?this.leaves:parts[first*24+20]===13?this.blades:this.opaque
        if(pipeline!==active){pass.setPipeline(pipeline);active=pipeline}
        const slot=indirect?this.batchMap[j/4]:-1
        if(compact!==(slot>=0)){
          compact=slot>=0
          pass.setBindGroup(0,compact?(shadow?this.sunCasters:this.reduced):this.group)
        }
        if(slot>=0)pass.drawIndexedIndirect(this.commands,slot*40+(shadow?20:0))
        else pass.drawIndexed(m[3],batches[j+2],0,0,first)
      }
      if(!shadow && effects){
        pass.setPipeline(this.fx)
        pass.setVertexBuffer(0,this.sprites)
        pass.draw(6,effects)
      }
      pass.end()
    }
    geometry(true)
    geometry(false)
    const pass=encoder.beginRenderPass({colorAttachments:[{
      view:this.context.getCurrentTexture().createView({format:this.format}),loadOp:'clear',storeOp:'store',clearValue:[0,0,0,1]
    }]})
    pass.setPipeline(this.finish)
    pass.setBindGroup(0,this.group)
    pass.setBindGroup(1,this.post)
    pass.draw(3)
    if(e.data(8)&&!this.hideHUD){
      pass.setPipeline(this.ui)
      pass.setBindGroup(1,this.overlay)
      pass.setVertexBuffer(0,this.hud)
      pass.draw(e.data(8))
    }
    pass.end()
    d.queue.submit([encoder.finish()])
  }
}