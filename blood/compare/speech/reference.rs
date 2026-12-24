use std::io::{self,BufRead};
use loqui_g2p::{G2p,Dialect,OovFallback};
#[derive(Debug)]
pub enum InklingError { InvalidRequest{message:String} }
mod kokoro { include!(concat!(env!("OUT_DIR"),"/kokoro.rs")); }
fn main() {
    let args:Vec<_>=std::env::args().collect();
    if args.len()==1 {
        let g=G2p::new(Dialect::American,OovFallback::Neural).unwrap();
        for line in io::stdin().lock().lines() { println!("{}",g.phonemize(&line.unwrap())); }
        return
    }
    let k=kokoro::Kokoro::open(args[1].clone()).unwrap();
    for (i,line) in io::stdin().lock().lines().enumerate() {
        let line=line.unwrap();
        let v:Vec<_>=line.split('\t').collect();
        let d=kokoro::Delivery{pace:v[2].parse().unwrap(), gain_db:v[3].parse().unwrap(),pause_ms:v[4].parse().unwrap(),warmth:0.,brightness:0.};
        let wav=k.speak(v[0].into(),std::fs::read("swift.style").unwrap(),d).unwrap();
        std::fs::rename("raw",format!("{i}.raw")).unwrap();
        std::fs::write(format!("{i}.rust.wav"),wav).unwrap();
    }
}
