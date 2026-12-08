
import test from "node:test";
import assert from "node:assert/strict";
import { validateCustomPlatform, validateCustomPlatforms, planCustomImport } from "../src/custom-platforms.mjs";
const row={id:"11111111-1111-4111-8111-111111111111",name:" My Stream ",url:"https://stream.example.com",category:"Movies & TV"};
test("validates and canonicalizes custom link without networking",()=>{
  assert.deepEqual(validateCustomPlatform(row),{...row,name:"My Stream",url:"https://stream.example.com/"});
  for(const url of ["http://example.com","https://user:pass@example.com","https://127.0.0.1","https://localhost","https://example.com:8443","https://example.com/?token=x","https://example.com/#abc","javascript:alert(1)"]) assert.throws(()=>validateCustomPlatform({...row,url}));
  assert.throws(()=>validateCustomPlatform({...row,name:"a\nb"}));
  assert.throws(()=>validateCustomPlatform({...row,category:"Unknown"}));
});
test("rejects duplicate IDs and canonical URLs and enforces collection size",()=>{
  assert.throws(()=>validateCustomPlatforms([row,row]),/Duplicate/);
  assert.throws(()=>validateCustomPlatforms([row,{...row,id:"22222222-2222-4222-8222-222222222222",url:row.url+"/"}]),/Duplicate/);
  assert.throws(()=>validateCustomPlatforms(Array(51).fill(row)),/50/);
});
test("additive import preserves local IDs and URL collisions",()=>{
  const other={...row,id:"22222222-2222-4222-8222-222222222222",url:"https://other.example.com/"};
  assert.deepEqual(planCustomImport([row,other],[{...row,name:"Edited locally"}]),[{...other,name:"My Stream"}]);
  assert.deepEqual(planCustomImport([{...other,url:row.url}],[row]),[]);
});
