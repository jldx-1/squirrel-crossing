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
const V = GPUShaderStage.VERTEX, F = GPUShaderStage.FRAGMENT
const texture = (binding,dimension='2d',sampleType='float')=>({
  binding,visibility:F,texture:{viewDimension:dimension,sampleType}
})
const sampler = (binding,type='filtering')=>({binding,visibility:F,sampler:{type}})
const bindBuffer = (binding,type='read-only-storage',visibility=V)=>({binding,visibility,buffer:{type}})
const shader = async name=>{
  const response=await fetch(new URL(name+'.wgsl?v=291386738393',import.meta.url))
  if(!response.ok) throw Error('Could not load '+name+' shader')
  return response.text()
}

export class Renderer {
  constructor(device,canvas,assets,load) {
    this.device=device
    this.canvas=canvas
    this.context=canvas.getContext('webgpu')
    this.format=navigator.gpu.getPreferredCanvasFormat()
    this.context.configure({device,format:this.format,alphaMode:'opaque'})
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
    this.global=buffer(384*4,B.UNIFORM)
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
    const mats=layout(sampler(0),...[1,2,3,4,5].map(i=>texture(i,'2d-array')))
    const shadow=layout(texture(0,'2d','depth'),sampler(1,'comparison'))
    const post=layout(texture(0),texture(1,'2d','depth'),sampler(2))
    const overlay=layout(texture(0),sampler(1))
    this.group=group(world,{buffer:this.global},{buffer:this.objects},{buffer:this.bones})
    this.light=group(shadow,this.shadowView,d.createSampler({compare:'less-equal',minFilter:'linear',magFilter:'linear'}))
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
    }
    const [common,worldCode,coastCode,uiCode,fxCode]=await Promise.all(['common','world','coast','ui','effects'].map(shader))
    const compile=async(code,label)=>{
      const m=d.createShaderModule({code:common+'\n'+code,label})
      const errors=(await m.getCompilationInfo()).messages.filter(v=>v.type==='error')
      if(errors.length) throw Error(label+': '+errors.map(e=>e.lineNum+' '+e.message).join('\n'))
      return m
    }
    const [scene,coast,ui,fx]=await Promise.all([compile(worldCode,'world'),compile(coastCode,'coast'),compile(uiCode,'ui'),compile(fxCode,'effects')])
    const pipe=(module,vs,fs,layouts,buffers,targets,depthStencil)=>d.createRenderPipelineAsync({
      label:fs, layout:d.createPipelineLayout({bindGroupLayouts:layouts}),
      vertex:{module,entryPoint:vs,buffers},fragment:{module,entryPoint:fs,targets},
      primitive:{topology:'triangle-list',cullMode:'none'},depthStencil
    })
    const color={format:'rgba16float'}
    const pipelines=Promise.all([
      pipe(scene,'shadow','shadowMask',[world,mats],vertex,[],{...depthState,depthBias:2,depthBiasSlopeScale:1.25}),
      pipe(scene,'scene','shade',[world,mats,shadow],vertex,[color],depthState),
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
    this.materials=group(mats,repeat,built,relief,scans,scalars,this.tv.createView())
    this.overlay=group(overlay,atlas,linear)
    ;[this.cast,this.opaque,this.glass,this.finish,this.fx,this.ui]=ready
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
    const uniforms=new Float32Array(e.memory.buffer,e.data(0),352)
    const scale=uniforms[78]
    this.resize(Math.max(1,Math.round(canvas.width*scale)),Math.max(1,Math.round(canvas.height*scale)))
    const write=(dst,at,length)=>{
      if(length>dst.size)throw Error('Scene exceeded its buffer capacity')
      if(length)d.queue.writeBuffer(dst,0,e.memory.buffer,e.data(at),length)
    }
    write(this.global,0,352*4)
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
    // Reject whole off-map caster batches before submitting vertex work. The
    // conservative bound keeps trees at the shadow edge, even during wind.
    const parts=new Float32Array(e.memory.buffer,e.data(1),e.data(2)*24)
    const light=new Float32Array(e.memory.buffer,e.data(0)+32*4,16)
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
        if(Math.max(Math.abs(u),Math.abs(v))<=1.01+bound)return true
      }
      return false
    }
    const encoder=d.createCommandEncoder()
    const geometry=(shadow)=>{
      const pass=encoder.beginRenderPass({
        colorAttachments:shadow?[]:[{view:this.colorView,loadOp:'clear',storeOp:'store',clearValue:[.17,.31,.51,1]}],
        depthStencilAttachment:{view:shadow?this.shadowView:this.depthView,depthLoadOp:'clear',depthStoreOp:'store',depthClearValue:1}
      })
      pass.setPipeline(shadow?this.cast:this.opaque)
      pass.setBindGroup(0,this.group)
      pass.setBindGroup(1,this.materials)
      if(!shadow)pass.setBindGroup(2,this.light)
      let glass=false
      for(let j=0;j<batches.length;j+=4){
        if(batches[j+3] && !glass){
          if(shadow)break
          pass.setPipeline(this.glass)
          glass=true
        }
        const mesh=batches[j]
        let geometry=this.assets.meshes[mesh]
        // Keep a fully skinned, resident actor on screen during a close-up upgrade.
        if(mesh===2 && !this.files.has(geometry[0]))geometry=this.assets.meshes[62]
        if(mesh>=387 && mesh<405 && !this.files.has(geometry[0])){
          const first=mesh-(mesh-387)%3
          geometry=this.assets.meshes.slice(first,first+3).find(m=>this.files.has(m[0]))||geometry
        }
        const [file,offset,n,indices]=geometry
        if(!n||!indices)continue
        if(shadow && indices*batches[j+2]>30000 &&
          !reachesShadow(geometry[4],geometry[5],batches[j+1],batches[j+2]))continue
        const gpu=this.files.get(file)
        if(!gpu)continue
        pass.setVertexBuffer(0,gpu,offset,n*32)
        pass.setIndexBuffer(gpu,'uint32',offset+n*32,indices*4)
        pass.drawIndexed(indices,batches[j+2],0,0,batches[j+1])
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
      view:this.context.getCurrentTexture().createView(),loadOp:'clear',storeOp:'store',clearValue:[0,0,0,1]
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