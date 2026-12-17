// Package the transparent originals for both video paths, the picker and the catalogue.
const {createCanvas,loadImage}=require('@napi-rs/canvas');
const fs=require('fs');
const dir=__dirname+'/../Art';
// Source pixels: centre of the edge touching the forehead, temple span (excluding
// the tassel), vertical scale. The ushanka is fitted by its inner ear-flap spacing.
const styles=[
  ['classic','Классика',551,875,1015,0.965],
  ['frost','Иней',621,1042,990,0.895],
  ['elf','Эльф',688,886,1015,0.965],
  ['nordic','Север',626,1108,1080,0.835],
  ['stars','Звездочёт',590,970,1010,0.955],
  ['ushanka','Ушанка',622,653,882,0.875]
];

// Bake a subtle contact shadow only under the brim, fading out at the temples.
// Neither live renderer needs to blur anything per frame.
function shadeForehead(ctx){
  const mask=createCanvas(1500,1440), m=mask.getContext('2d');
  m.shadowColor='rgba(38,18,14,0.36)';
  m.shadowBlur=22;
  m.shadowOffsetY=13;
  m.drawImage(ctx.canvas,0,0);
  m.shadowColor='transparent';
  m.globalCompositeOperation='destination-in';
  const fade=m.createLinearGradient(300,0,1200,0);
  fade.addColorStop(0,'transparent'); fade.addColorStop(0.16,'black');
  fade.addColorStop(0.84,'black'); fade.addColorStop(1,'transparent');
  m.fillStyle=fade; m.fillRect(0,0,1500,1440);
  ctx.save();
  ctx.globalCompositeOperation='destination-over';
  ctx.drawImage(mask,0,870,1500,190,0,870,1500,190);
  ctx.restore();
}

async function build(){
const sheet=createCanvas(1260,708), c=sheet.getContext('2d');
const bg=c.createLinearGradient(0,0,1260,708);
bg.addColorStop(0,'#102e2e');bg.addColorStop(1,'#0b2022');
c.fillStyle=bg;c.fillRect(0,0,1260,708);
for (const [i,[id,label,x,y,span,sy]] of styles.entries()){
  const full=createCanvas(1500,1440);
  const ctx=full.getContext('2d');
  const input=await loadImage(dir+'/Originals/'+id+'.png');
  if(input.width!==1254 || input.height!==1254)throw Error('Check source registration: '+id);
  // Allow some room for hair outside the measured face. The ear flaps
  // already give the ushanka that extra width.
  const sx=(id==='ushanka' ? 1000 : 1060)/span;
  ctx.imageSmoothingQuality='high';
  ctx.drawImage(input,750-x*sx,940-y*sy,input.width*sx,input.height*sy);
  let minX=1500,minY=1440,maxX=0,maxY=0;
  const pixels=ctx.getImageData(0,0,1500,1440).data;
  for(let i=3;i<pixels.length;i+=4) if (pixels[i]>24) {
    const x=(i>>2)%1500,y=Math.floor((i>>2)/1500);
    minX=Math.min(minX,x); maxX=Math.max(maxX,x);
    minY=Math.min(minY,y); maxY=Math.max(maxY,y);
  }
  if(minX<6 || maxX>1493 || minY<6 || maxY>1433 || maxX-minX<960)throw Error('Clipped artwork: '+id);
  if(pixels[(905*1500+750)*4+3]<220 || pixels[(990*1500+750)*4+3]>35)
    throw Error('Incorrect forehead registration: '+id);
  const tile=createCanvas(600,460), t=tile.getContext('2d');
  const r=Math.min(574/(maxX-minX),438/(maxY-minY));
  t.imageSmoothingQuality='high';
  t.translate(300,230);t.scale(r,r);
  t.drawImage(full,-(maxX+minX)/2,-(maxY+minY)/2);
  shadeForehead(ctx);
  fs.writeFileSync(dir+'/Hat-'+id+'.png',full.toBuffer('image/png'));
  fs.writeFileSync(dir+'/Tile-'+id+'.png',tile.toBuffer('image/png'));
  c.save();
  c.translate(i%3*410+15,Math.floor(i/3)*345+9);
  c.beginPath();c.roundRect(9,8,392,328,24);c.fillStyle='#ffffff0b';c.fill();
  c.drawImage(tile,46,19,318,244);
  c.fillStyle='#f6faf3';c.textAlign='center';c.font='600 25px "Arial"';c.fillText(label,205,306);
  c.restore();
  console.log(id,minX,minY,maxX,maxY);
}
fs.writeFileSync(__dirname+'/../docs/hats.png',sheet.toBuffer('image/png'));
}
build().catch(e=>{ console.error(e); process.exitCode=1; });
