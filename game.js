const el = id => document.getElementById(id)
const canvas=el('game'), cover=el('cover'), tools=el('tools'), progress=el('progress')
const stats=el('stats'), message=el('message'), amount=el('amount'), restart=el('return')
const encoder=new TextEncoder(), decoder=new TextDecoder()
let e, renderer, device, assets, stopped=false, exited=false, loading=true, state=0
let lastTime=0, lastSave=0, frameCount=0, fps=0, startTime=0, pendingFrames=0, generation=0
let received=0, expected=0, busy=0, errorText='', toastId
const waiters=[]
const saveKey=i=>'squirrel-crossing.v1.'+['neighborhood','island','settings'][i]
function fail(error) {
  if(stopped)return
  console.error(error)
  stopped=true
  document.exitPointerLock?.()
  tools.hidden=true
  cover.hidden=false
  amount.hidden=progress.hidden=true
  message.textContent=errorText || error.message || String(error)
  restart.hidden=false
  restart.textContent='Try again'
  restart.onclick=()=>location.reload()
  el('hint').textContent='Use a WebGPU browser with hardware acceleration enabled. This game requires HTTPS or localhost.'
}
window.addEventListener('unhandledrejection',ev=>fail(ev.reason))
window.addEventListener('error',ev=>fail(ev.error || ev.message))
function toast(text) {
  const n=el('notice')
  n.hidden=false
  n.textContent=text
  clearTimeout(toastId)
  toastId=setTimeout(()=>n.hidden=true,3900)
}
function copy(bytes) {
  const ptr=e.buffer(bytes.byteLength)
  new Uint8Array(e.memory.buffer,ptr,bytes.byteLength).set(bytes)
}
function report(){
  progress.value=expected?Math.min(99,100*received/expected):0
  amount.textContent=(received/1048576).toFixed(1)+' MiB'
}
async function stream(key) {
  const [path,length,size]=assets.streams[key]
  expected+=length
  if(busy>=5)await new Promise(resolve=>waiters.push(resolve))
  else busy++
  try {
    const response=await fetch('./game/'+path)
    if(!response.ok)throw Error('Download failed for '+key+' (HTTP '+response.status+')')
    const bytes=new Uint8Array(await response.arrayBuffer())
    received+=length
    if(loading)report()
    let out=bytes
    if(bytes[0]===31 && bytes[1]===139){
      const raw=new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'))
      out=new Uint8Array(await new Response(raw).arrayBuffer())
    }
    if(size!==out.byteLength)throw Error('Incomplete download for '+key)
    return out
  } finally {
    if(waiters.length)waiters.shift()()
    else busy--
  }
}
function collisionMesh(i){
  return i!==2 && (i<62 || i>64) && (i<139 || i>=145) && (i<369 || i>=405) && i<410
}
function applyCollision(bytes,id) {
  assets.meshes.forEach(([file,offset,n,length],i)=>{
    if(file!==id||!n||!collisionMesh(i))return
    copy(bytes.subarray(offset,offset+32*n+length*4))
    e.collision(i,n)
  })
}
function resize() {
  const max=device.limits.maxTextureDimension2D
  const scale=Math.min(devicePixelRatio,max/innerWidth,max/innerHeight)
  canvas.width=Math.max(1,Math.round(innerWidth*scale))
  canvas.height=Math.max(1,Math.round(innerHeight*scale))
}
function persist(includeRun=true) {
  if(!e||stopped||loading)return
  try {
    for(const slot of includeRun?[e.data(10),2]:[2]){
      const n=e.save(slot)
      if(n)localStorage.setItem(saveKey(slot),decoder.decode(new Uint8Array(e.memory.buffer,e.data(9),n)))
    }
  }catch(err){toast('This browser could not save progress locally.')}
}
function readSaves(slots){
  try {
    for(const slot of slots){
      const text=localStorage.getItem(saveKey(slot))
      if(text){copy(encoder.encode(text));e.restore(slot)}
    }
  }catch(err){toast('Local saves are unavailable.')}
}
let context, gain, scheduled=0
function enableAudio(){
  if(!context){
    context=new AudioContext({sampleRate:48000,latencyHint:'interactive'})
    gain=context.createGain()
    gain.connect(context.destination)
  }
  if(context.state==='suspended')context.resume()
}
function mixAudio(){
  if(context?.state!=='running')return
  const time=context.currentTime
  if(scheduled>time+.055)return
  gain.gain.value=new Float32Array(e.memory.buffer,e.data(0),96)[88]
  scheduled=Math.max(scheduled,time+.006)
  const n=2400, ptr=e.sound(n)
  const samples=new Int16Array(e.memory.buffer,ptr,n*2)
  const block=context.createBuffer(2,n,48000)
  for(let c=0;c<2;c++){
    const data=block.getChannelData(c)
    for(let i=0;i<n;i++)data[i]=samples[2*i+c]/32768
  }
  const source=context.createBufferSource()
  source.buffer=block
  source.connect(gain)
  source.start(scheduled)
  scheduled+=n/48000
}
function lock(){
  if(document.pointerLockElement===canvas)return
  try {
    const request=canvas.requestPointerLock()
    request?.catch(()=>toast('Click the game to capture the mouse.'))
  }catch(err){toast('Click the game to capture the mouse.')}
}
function sync(gesture=false){
  const next=e.status()
  if(next===state)return
  if(next===4){
    exited=true
    cover.hidden=false
    restart.hidden=false
    el('loading').hidden=true
    tools.hidden=true
    context?.suspend()
  }
  if(next===1 && gesture)lock()
  if(next!==1)renderer.hideHUD=false
  if(next!==1 && document.pointerLockElement)document.exitPointerLock()
  if(next===2 || (state===1&&next===3))persist()
  if(next===0||next===1)persist(false)
  state=next
  el('full').hidden=state===1
}
function pause(){
  if(!stopped&&!loading&&!exited&&state===1){e.pause();sync()}
}
function events(){
  window.addEventListener('resize',resize)
  document.addEventListener('pointerlockchange',()=>{
    if(document.pointerLockElement!==canvas)pause()
  })
  window.addEventListener('blur',pause)
  window.addEventListener('pagehide',()=>persist())
  document.addEventListener('visibilitychange',()=>{
    lastTime=0
    if(document.hidden){pause();context?.suspend()}
    else if(!exited)context?.resume()
  })
  window.addEventListener('keydown',keyboard)
  window.addEventListener('keyup',keyboard)
  function keyboard(ev){
    if(stopped||loading||exited||ev.metaKey||ev.code==='F11'||ev.code==='F12')return
    if(ev.repeat){ev.preventDefault();return}
    const down=ev.type==='keydown'
    if(ev.ctrlKey && ev.code==='KeyL')return
    ev.preventDefault()
    if(down)enableAudio()
    if(ev.code==='F3'&&down)stats.hidden=!stats.hidden
    if(ev.code==='F2'&&down&&state===1)renderer.hideHUD=!renderer.hideHUD
    if(ev.code==='Escape'&&document.pointerLockElement){document.exitPointerLock();return}
    copy(encoder.encode(ev.code))
    e.key(down)
    sync(down)
  }
  canvas.addEventListener('contextmenu',ev=>ev.preventDefault())
  canvas.addEventListener('wheel',ev=>{
    ev.preventDefault()
    if(state===1)e.wheel(-Math.sign(ev.deltaY))
  },{passive:false})
  function pointer(ev) {
    if(stopped||loading||exited)return
    const move=ev.type==='mousemove', down=ev.type==='mousedown'
    if(down){
      enableAudio()
      canvas.focus()
      if(state===1 && !document.pointerLockElement){lock();return}
    }
    const play=state===1
    if(play && move && !document.pointerLockElement)return
    const x=play?ev.movementX:ev.clientX*canvas.width/innerWidth
    const y=play?ev.movementY:ev.clientY*canvas.height/innerHeight
    e.pointer(x,y,move?-1:ev.button,down)
    sync(down)
  }
  // Pointer events suppress additional buttons on a mouse that already has
  // one button down. Independent button transitions are needed for aim + fire.
  for(const name of ['mousemove','mousedown','mouseup'])canvas.addEventListener(name,pointer)
  el('full').onclick=()=>{
    const request=document.fullscreenElement?document.exitFullscreen():document.documentElement.requestFullscreen()
    request.catch(()=>toast('Use F11 to toggle fullscreen.'))
    canvas.focus()
  }
  restart.onclick=()=>{
    exited=false
    cover.hidden=true
    tools.hidden=false
    state=0
    lastTime=0
    enableAudio()
    canvas.focus()
  }
}
async function loadScene(first) {
  loading=true
  document.title="Squirrel Crossing · "+(e.data(10)?"Tidal Cove":"Neighborhood")
  cover.style.setProperty('--view',e.data(10)?'url(./cove.jpg)':'url(./street.jpg)')
  const active=++generation
  e.frame(canvas.width,canvas.height,0,0)
  const ids=renderer.visible(e)
  // A camera switch or close pass can select the detailed squirrel for the
  // first time mid-stride. Finish decoding every avatar tier and uploading
  // its vertex data while the map is loading, before the first playable frame.
  for(const mesh of [2,62,63,64]){
    const file=assets.meshes[mesh][0]
    if(!renderer.resident.has(file)&&!ids.includes(file))ids.push(file)
  }
  if(ids.length){
    cover.hidden=false
    el('loading').hidden=false
    restart.hidden=true
    tools.hidden=true
    message.textContent=e.data(10)?'Arriving at Tidal Cove':'Exploring the neighborhood'
    await Promise.all(ids.map(id=>renderer.loadFile(id)))
  }
  if(active!==generation||stopped)return
  renderer.draw(e)
  await device.queue.onSubmittedWorkDone()
  if(stopped)return
  progress.value=100
  cover.hidden=true
  tools.hidden=false
  loading=false
  lastTime=0
  canvas.focus()
  if(first){events();requestAnimationFrame(loop)}
}
let map
function loop(now){
  if(stopped)return
  requestAnimationFrame(loop)
  if(loading||exited||document.hidden)return
  if(pendingFrames>=2){mixAudio();return}
  if(map!==e.data(10)){
    map=e.data(10)
    persist(false)
    loadScene(false)
    return
  }
  const dt=lastTime?(now-lastTime)*.001:0
  lastTime=now
  if(!startTime)startTime=now
  if(now-startTime>=750){
    fps=1000*frameCount/(now-startTime)
    stats.textContent=Math.round(fps)+' FPS · '+canvas.width+' × '+canvas.height
    startTime=now
    frameCount=0
  }
  frameCount++
  e.frame(canvas.width,canvas.height,dt,fps)
  sync()
  for(const id of renderer.visible(e))renderer.loadFile(id)
  renderer.draw(e)
  pendingFrames++
  device.queue.onSubmittedWorkDone().then(()=>pendingFrames--)
  mixAudio()
  if(state===1&&now-lastSave>30000){lastSave=now;persist()}
}
async function boot() {
  if(!window.isSecureContext||!navigator.gpu)throw Error('WebGPU is unavailable in this browser.')
  const adapter=await navigator.gpu.requestAdapter({powerPreference:'high-performance'})
  if(!adapter)throw Error('No WebGPU graphics adapter was found.')
  const requiredFeatures=adapter.features.has('indirect-first-instance')?['indirect-first-instance']:[]
  device=await adapter.requestDevice({requiredFeatures})
  device.addEventListener('uncapturederror',ev=>fail(ev.error))
  device.lost.then(info=>fail(Error('The graphics device disconnected. '+info.message)))
  resize()
  message.textContent='Loading Squirrel Crossing'
  const result=await fetch('./manifest.json?v=c4f296d4f15f')
  if(!result.ok)throw Error('Could not read the game manifest.')
  assets=await result.json()
  const {Renderer}=await import('./renderer.js?v=c4f296d4f15f')
  renderer=new Renderer(device,canvas,assets,stream)
  const wasm=stream('browser').then(async bytes=>{
    const instance=await WebAssembly.instantiate(bytes,{env:{
      log_error(ptr,len){errorText=decoder.decode(new Uint8Array(e.memory.buffer,ptr,len));console.error(errorText)}
    }})
    e=instance.instance.exports
  })
  const ids=new Set(assets.meshes.filter((m,i)=>m[2]&&collisionMesh(i)).map(m=>m[0]))
  const colliders=wasm.then(()=>Promise.all([...ids].map(id=>renderer.loadFile(id,applyCollision))))
  const [rig]=await Promise.all([stream('rig'),renderer.start(),colliders])
  if(stopped)return
  message.textContent='Preparing physics and animation'
  await new Promise(r=>setTimeout(r,25))
  readSaves([2])
  copy(rig)
  e.web_init()
  readSaves([0,1])
  map=e.data(10)
  await loadScene(true)
}
boot().catch(fail)
