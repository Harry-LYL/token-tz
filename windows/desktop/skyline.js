'use strict';
// Render only when the city or day/night changes. All geometry is local.
function skyline(city, night) {
  const rect=(x,y,w,h,fill,opacity=1)=>`<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="${fill}" opacity="${opacity}"/>`;
  const dot=(x,y,r,fill,opacity=1)=>`<circle cx="${x}" cy="${y}" r="${r}" fill="${fill}" opacity="${opacity}"/>`;
  const repeat=(n,fn)=>Array.from({length:n},(_,i)=>fn(i)).join('');
  const line=(d,width,color='var(--near)',opacity=1)=>`<path d="${d}" fill="none" stroke="${color}" stroke-width="${width}" opacity="${opacity}"/>`;
  const tower=(x,y,w,tone,lights=false)=>rect(x,y,w,134-y,tone)+rect(x,y,w*.24,134-y,'white',.15)+
    (lights?repeat(Math.floor((133-y)/3),i=>i%4===1?'':rect(x+w*.34,y+1.4+3*i,w*.5,.6,'var(--window)')):'');
  let sky = night
    ? repeat(22,i=>dot(147+(i*31)%103,29+(i*23)%53,i%4===0?.83:.5,'white',.82))+
      '<path d="M207 33a13 13 0 1 0 14 19q-17 4-14-19" fill="#fff4cc"/>'
    : dot(205,49,24,'var(--sun)',.16)+dot(205,49,18,'var(--sun)',.27)+dot(205,49,12,'var(--sun)')+
      line('M162 46l3 1 3-2M174 51l3 1 3-2M158 54l3 1 3-2',.9,'var(--near)',.65);
  sky+=`<path d="M214 68q3-5 10-4c2-13 18-14 21-3q9-1 12 7M128 76q3-6 10-4c1-10 15-10 18-2q9 1 10 6" fill="white" opacity="${night?.09:.4}"/>`;
  let cityscape=repeat(36,i=>tower(i*7,106+(i*17+i*i*3)%16,7+i%7,'var(--far)'))+
    repeat(23,i=>tower(i*12,115+(i*13)%11,9+i%6,'var(--mid)'));
  const near='var(--near)',rim='var(--rim)';
  if(city==='Asia/Singapore'){
    cityscape+=repeat(3,i=>{
      const x=118+i*20;
      return `<path d="M${x} 93h14l-5 39h-15Z" fill="${near}"/>`+
        repeat(11,j=>rect(x+2-j*.4,96+j*3,9,.66,'var(--window)'));
    });
    cityscape+='<path d="M109 90l73-4q-3 7-11 7l-52 2q-7-1-10-5M92 119l11 2v-7l9 7 5-5 3 6 11-3-12 9h-15Z" fill="var(--rim)"/>';
    cityscape+=rect(106,127,10,7,rim)+rect(123,86,15,3,near)+dot(155,86,2,near);
    cityscape+=line('M196 133l11-27 11 27',2)+dot(207,106,2,rim)+
      '<circle cx="207" cy="106" r="21" stroke="var(--near)" stroke-width="1.25" fill="none"/>'+
      repeat(20,i=>{
        const x=207+21*Math.cos(Math.PI*i/10),y=106+21*Math.sin(Math.PI*i/10);
        return line(`M207 106L${x} ${y}`,.55,near,.6)+dot(x,y,1.45,near);
      });
  }else if(city==='Asia/Shanghai'){
    cityscape+='<path fill="var(--near)" d="M207 134l3-54 12-6 4 60M183 134l5-43h12l3 43Z"/>'+
      '<path fill="var(--rim)" opacity=".53" d="M216 134l5-58 2 13-1 45Z"/>'+
      rect(191,93,7,5,'var(--far)')+repeat(13,i=>rect(211,84+i*3,11,.6,'var(--window)'))+
      repeat(6,i=>tower(173-i,99+i*4,5+i*2,near))+rect(175,88,1,13,rim)+
      line('M133 134l12-15 12 15M145 85v35M142 94v28M148 94v28',1.8,rim)+rect(144.5,67,1,31,rim);
    for(const [y,r] of [[79,2.7],[95,6.5],[119,8.4]]){
      cityscape+=dot(145,y,r,rim)+rect(144-r,y-.7,2*r+2,1.4,near)+dot(145-.32*r,y-.41*r,.25*r,'var(--window)');
    }
  }else{
    cityscape+=repeat(9,i=>tower(110+i*17,100+(i*13)%26,14,near,true))+
      tower(173,85,14,near,true)+tower(176,81,8,rim)+rect(179,71,1,16,rim)+tower(211,91,13,rim,true);
  }
  cityscape+=repeat(8,i=>tower(14*i,110+(i*7)%16,11,near,true))+
    repeat(30,i=>rect(i*9,128+(i*13)%6,9,5,rim))+
    rect(0,133,250,11,near)+rect(0,134,250,8,'var(--mid)',.66)+
    repeat(33,i=>rect((i*31)%249,135+i%8,2+(i*3)%8,.64,'var(--window)',.46));
  return `<svg viewBox="0 0 250 144" preserveAspectRatio="none">${sky}${cityscape}</svg>`;
}
