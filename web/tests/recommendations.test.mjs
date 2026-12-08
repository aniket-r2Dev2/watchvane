import test from "node:test";
import assert from "node:assert/strict";
import { rankShows } from "../src/recommendations.mjs";
const show = (id,genres,language,rating=0) => ({id,title:"Show "+id,genres,language,rating,link:"https://www.tvmaze.com/shows/"+id});
const a=show(1,["Drama","Comedy"],"English",1), b=show(2,["Drama"],"French",10), c=show(3,["Horror"],"English"), d=show(4,["Drama"],"French",0);
test("matches explicit preferences with native weights and stable source order",()=>{
  const result=rankShows([b,a,c,d],{genres:[" drama ","COMEDY"],languages:["english"]});
  assert.deepEqual(result.map(x=>[x.show.id,x.score]),[[1,8],[2,3],[4,3],[3,2]]);
  assert.deepEqual(result[0].reasons,["Genre: Comedy","Genre: Drama","Language: English"]);
});
test("no preferences or no matching preferences do not fabricate recommendations",()=>{
  assert.deepEqual(rankShows([a],{}),[]);
  assert.deepEqual(rankShows([a],{genres:["Horror"]}),[]);
  assert.deepEqual(rankShows([a],{genres:["Drama"]},[],0),[]);
});
test("saved and watched shows excluded; duplicate IDs and invalid links rejected",()=>{
  const saved=[{kind:"show",link:a.link,watchedAt:null},{kind:"show",link:b.link,watchedAt:1},{kind:"bookmark",link:c.link}];
  const result=rankShows([a,b,c,c,{...d,link:"https://bad.example"}],{genres:["Drama","Horror"]},saved);
  assert.deepEqual(result.map(x=>x.show.id),[3]);
});
test("normalizes diacritics, ignores duplicate preferences and genres, bounds output",()=>{
  const e=show(5,["Comédie","Comedie"],"Français");
  const result=rankShows([e,b,d],{genres:["comedie","COMÉDIE","Drama"],languages:["francais"]},[],1);
  assert.deepEqual(result.map(x=>x.score),[5]);
  assert.deepEqual(result[0].reasons,["Genre: Comédie","Language: Français"]);
});
test("does not mutate input and ratings do not influence ties",()=>{
  const input=Object.freeze([Object.freeze(d),Object.freeze(b)]);
  const result=rankShows(input,{genres:["Drama"]});
  assert.deepEqual(result.map(x=>x.show.id),[4,2]);
});
