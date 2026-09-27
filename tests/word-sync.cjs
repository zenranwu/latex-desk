'use strict';
const assert=require('assert/strict'),fs=require('fs'),path=require('path');
const {refine}=require('../extension/word-sync.cjs');
const checks=[];
function match(name,source,word,{before='',after=word,line=1,last=false,expected=last?source.lastIndexOf(word):source.indexOf(word)}={}){
 const result=refine(source,line,before,after,word);assert.ok(result,name);assert.equal(result.offset,expected,name);checks.push(name);
}
match('Bold command argument',String.raw`An ordinary \textbf{discovery} is here.`,'discovery');
match('Nested formatting',String.raw`\textbf{A nested \emph{important} finding}`,'important');
match('Across braces',String.raw`We \textbf{discover} new things.`,'discover',{before:'We ',after:'discover new things.'});
match('Multi-line formatting, SyncTeX at closing group', '\\textbf{\nA new\nscientific\ndiscovery\nchanges everything.\n}', 'discovery',{line:6,before:'scientific ',after:'discovery changes'});
match('PDF ligature normalization',String.raw`An \textbf{efficient} experiment.`,'eﬃcient',{expected:11});
match('Short explicitly selected word',String.raw`Our \emph{AI} tool.`,'AI');
match('Comments are not targets','% discovery\nA \\textbf{discovery}.','discovery',{line:2,last:true});
match('Labels are not targets',String.raw`\label{discovery} Real \textbf{discovery}.`,'discovery',{last:true});
match('Macro definitions are not targets',String.raw`\newcommand{\test}{discovery} Actual \textbf{discovery}.`,'discovery',{last:true});
match('CJK word inside formatting','这是\\textbf{科学发现}的新方法。','科学发现');
match('Text color skips its color name',String.raw`\textcolor{blue}{discovery}`,'discovery');
match('Hyperlink label skips URL',String.raw`\href{https://discovery.example}{discovery}`,'discovery',{last:true});
match('Repeated words resolved by surrounding context','First discovery appears. A final \\textbf{discovery} ends.', 'discovery',{before:'A final ',after:'discovery ends.',last:true});
for(const [name,source,before,after,selected] of [
 ['Ambiguous duplicates retain line positioning','discovery and discovery','','discovery','discovery'],
 ['Unknown macro expansion is not guessed',String.raw`\generated{discovery}`,'','discovery','discovery'],
 ['Math is not interpreted',String.raw`$\textbf{discovery}$`,'','discovery','discovery'],
 ['Absent PDF text retains line positioning','any source','','',''],
 ['Unknown source text retains line positioning','any source','','missing','missing'],
 ['Unrelated short partial match is rejected','prefix','','pre','']
]){assert.equal(refine(source,1,before,after,selected),undefined,name);checks.push(name);}
const long='other\n'.repeat(90)+'discovery';assert.equal(refine(long,1,'','discovery','discovery'),undefined);checks.push('No search outside SyncTeX neighbourhood');
const fallback=refine(String.raw`One \textbf{precise} result.`,1,'One ','precise result.');assert.equal(fallback.offset,12);checks.push('Older viewer without selected-word field');
fs.writeFileSync(path.join(__dirname,'word-sync-report.json'),JSON.stringify({date:new Date().toISOString(),checks},null,2)+'\n');
console.log(checks.length+' word-position checks passed.');
