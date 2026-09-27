'use strict';
// A conservative text projection, not a TeX interpreter. Every visible character
// keeps its original UTF-16 offset; unknown macros/math are barriers, not guesses.
const formats=new Set('textbf textit emph textrm textsf texttt textnormal textmd textup textsl textsc underline mbox textrm title author section subsection subsubsection paragraph subparagraph caption footnote thanks'.split(' '));
const declarations=new Set('bfseries mdseries itshape upshape slshape scshape rmfamily sffamily ttfamily normalfont small footnotesize scriptsize tiny large Large LARGE huge Huge raggedright centering'.split(' '));
function canonical(c){return c.normalize('NFKC').replace(/[‘’ʼ]/g,"'").replace(/[“”]/g,'"').replace(/[‐‑–—]/g,'-').replace(/[\s~]/gu,' ').replace(/\u00ad/g,'');}
function normalize(text){return canonical(text||'').replace(/ +/g,' ');}
function project(source){
 const out=[],map=[];
 const emit=(value,offset)=>{for(const c of canonical(value)){if(c===' '&&out.at(-1)===' ')continue;for(let j=0;j<c.length;j++){out.push(c[j]);map.push(offset);}}};
 function group(i,open='{',close='}'){
  if(source[i]!==open)return i;let depth=1;i++;
  while(i<source.length&&depth){if(source[i]==='\\'){i+=2;continue;}if(source[i]===open)depth++;if(source[i]===close)depth--;i++;}return i;
 }
 function args(i){
  while(i<source.length){const start=i;while(/[ \t]/.test(source[i]||'\0'))i++;
   if(source[i]==='{')i=group(i);else if(source[i]==='[')i=group(i,'[',']');else return start;
  }return i;
 }
 for(let i=0;i<source.length;){
  const c=source[i];
  if(c==='%'){while(i<source.length&&source[i]!=='\n')i++;continue;}
  if(c==='$'){
   const delimiter=source[i+1]==='$'?'$$':'$';const end=source.indexOf(delimiter,i+delimiter.length);
   emit('\ufffc',i);i=end<0?source.length:end+delimiter.length;continue;
  }
  if(c==='\\'){
   const m=source.slice(i+1).match(/^[a-zA-Z@]+/);
   if(!m){const next=source[i+1];if('%&#_${}'.includes(next||'\0'))emit(next,i+1);else emit(' ',i);i+=2;continue;}
   const name=m[0],start=i;i+=name.length+1;
   if(formats.has(name)||declarations.has(name)){if(source[i]==='*')i++;continue;}
   if(name==='textcolor'||name==='href'){while(/[ \t]/.test(source[i]||'\0'))i++;i=group(i);continue;}
   if(['LaTeX','TeX','textbackslash'].includes(name)){emit(name==='textbackslash'?'\\':name,start);continue;}
   if(['par','newline','linebreak'].includes(name)){emit(' ',start);continue;}
   i=args(i);emit('\ufffc',start);continue;
  }
  if(c==='{'||c==='}'){i++;continue;}
  if((c==='`'||c==="'")&&source[i+1]===c){emit('"',i);i+=2;continue;}
  emit(c,i);i++;
 }
 return {text:out.join(''),map};
}
function refine(source,line,before,after,selected=''){
 if(source.length>2_000_000||!Number.isFinite(line))return;
 const lines=source.split('\n');line=Math.max(1,Math.min(line,lines.length));
 // Bound the search to the SyncTeX neighbourhood, including multi-line groups.
 const startLine=Math.max(0,line-41),endLine=Math.min(lines.length,line+40);
 const start=lines.slice(0,startLine).reduce((n,s)=>n+s.length+1,0);
 const fragment=lines.slice(startLine,endLine).join('\n');if(fragment.length>100_000)return;
 const {text,map}=project(fragment),left=normalize(before).slice(-96),right=normalize(after).slice(0,96);
 let word=normalize(selected).trim();
 if(word.length>120||word.includes(' ')||!/[\p{L}\p{N}]/u.test(word))word='';
 // Double-click sends the beginning of the selected word. Ignore stale selections.
 if(word&&!right.startsWith(word))word='';
 if(!left&&!right)return;
 const candidates=[];
 for(let p=0;p<text.length;p++){
  if(word&&!text.startsWith(word,p))continue;
  if(word&&(/[\p{Script=Latin}\p{N}]/u.test(word[0])&&/[\p{Script=Latin}\p{N}]/u.test(text[p-1]||'')||/[\p{Script=Latin}\p{N}]/u.test(word.at(-1))&&/[\p{Script=Latin}\p{N}]/u.test(text[p+word.length]||'')))continue;
  let a=0,b=0;
  while(a<left.length&&p-a-1>=0&&text[p-a-1]===left[left.length-a-1])a++;
  while(b<right.length&&p+b<text.length&&text[p+b]===right[b])b++;
  const evidence=left.slice(left.length-a)+right.slice(0,b);
  if(!word&&(a+b<6||(evidence.match(/[\p{L}\p{N}]/gu)||[]).length<4))continue;
  candidates.push({p,score:a+b});
 }
 if(!candidates.length)return;
 candidates.sort((a,b)=>b.score-a.score);
 const best=candidates[0],second=candidates[1];
 // Repeated words with indistinguishable context retain the native line result.
 if(second&&best.score-second.score<4)return;
 const offset=start+map[best.p];
 const end=word?start+map[best.p+word.length-1]+1:offset;
 return {offset,end,word,score:best.score};
}
module.exports={project,normalize,refine};
