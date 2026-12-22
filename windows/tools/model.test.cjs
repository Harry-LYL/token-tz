'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const {Show,parseSettings,defaults,cast,layout,inside}=require('../model.cjs');
const file=name=>path.join(__dirname,'..','icons',name+'.png');
test('15 visitors, unique per shuffle, two acts, no repeat at boundary',()=>{
  assert.equal(cast.length,15);
  const show=new Show('random','cat');
  let prev='cat';
  for(let cycle=0;cycle<60;cycle++){
    const bag=new Set();
    for(let j=0;j<15;j++){
      const current=show.pet;
      assert.notEqual(current,prev);
      bag.add(current);
      const acts=new Set();
      let ms=0;
      for(let k=0;k<2;k++){
        do {
          assert.equal(show.pet,current);
          const [key,wait]=show.next(false,false);
          acts.add(key.split('-')[1]);ms+=wait;
        }while(show.step!==0);
      }
      assert.equal(acts.size,2);
      assert([7670,8080,8210].includes(ms));
      prev=current;
    }
    assert.equal(bag.size,15);
  }
});
test('all daytime and night frames exist, cat uses four acts, gentle has no rapid motion',()=>{
  for(const id of [...cast,'daylight']) {
    const show=new Show(id),poses=new Set();
    for(let i=0;i<120;i++) {
      const [frame,ms]=show.next(false,false);
      poses.add(frame);
      assert(fs.existsSync(file(frame)));assert(ms>=140);
    }
    assert.equal(poses.size,id==='cat'?20:id==='daylight'?1:10);
    for(let i=0;i<60;i++) assert(fs.existsSync(file(show.next(true,false)[0])));
    for(let i=0;i<5;i++) assert(show.next(false,true)[1]>=4000);
  }
});
test('invalid config cannot enable following, restore excludes retired animals',()=>{
  assert.equal(defaults.auto,false);
  for(const patch of [{pet:'crab'},{port:65536},{interval:0},{startup:'yes'},{auto:'true'},{clock:'fake'},{x:'shell'}]) {
    assert.throws(()=>parseSettings(patch));
    assert.deepEqual(parseSettings(patch,defaults,false),defaults);
  }
  assert.equal(parseSettings({pet:'cat',clock:'Asia/Tokyo'}).pet,'cat');
});
test('top edge ignored, negative monitor positions and offsets kept within display',()=>{
  for (const width of [800,1280,2560]) for(const offset of [-480,0,480]){
    const bounds={x:-width,y:-25,width,height:1400};
    const {island,pill,trigger}=layout(bounds,offset);
    for(const r of [island,pill,trigger]){
      assert(r.x>=bounds.x);assert(r.x+r.width<=0);
    }
    assert.equal(inside({x:trigger.x+1,y:-23},trigger),false);
    assert.equal(inside({x:trigger.x+1,y:-20},trigger),true);
  }
});
