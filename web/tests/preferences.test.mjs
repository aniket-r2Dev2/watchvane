import test from "node:test";
import assert from "node:assert/strict";
import { validatePreferences, parsePreferenceFields } from "../src/preferences.mjs";
test("explicit preferences trim and normalize, allowing empty selections",()=>{
  assert.deepEqual(parsePreferenceFields(" Drama , Comedy ", " English "),{genres:["Drama","Comedy"],languages:["English"]});
  assert.deepEqual(parsePreferenceFields("",""),{genres:[],languages:[]});
});
test("reject duplicates, controls, unsupported shapes and excessive lengths",()=>{
  for(const genres of [["Drama"," drama "],["Comédie","Comedie"],["a\nb"],[""],["x".repeat(61)],Array(21).fill("x"),["x,y"],null]) assert.throws(()=>validatePreferences({genres,languages:[]}));
  assert.throws(()=>validatePreferences(null));
});
