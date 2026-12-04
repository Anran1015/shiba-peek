import AppKit
import Testing
@testable import ShibaPeek

@MainActor
struct AwakeTailTests {
    @Test func separatedBurstsAndFreshDelayAfterSleepOrReducedMotion() {
        var clock=AwakeTail(), active=false, starts=0
        var levels=Set<Int>()
        for i in 0..<1200 {
            let t=Double(i)/25
            let motion=clock.sample(at:t,enabled:true,random:{ 0.4 })
            #expect((0..<145).contains(motion.atlasFrame))
            if t<5.4 { #expect(motion == .still) }
            if motion != .still && !active { starts += 1 }
            active = motion != .still; levels.insert(motion.twist)
        }
        #expect(starts >= 5 && starts < 10 && levels == Set([-2,-1,0,1,2]))
        for i in 0..<100 { #expect(clock.sample(at:50+Double(i)/25,enabled:false) == .still) }
        for i in 0..<75 { #expect(clock.sample(at:56+Double(i)/25,enabled:true,random:{0}) == .still) }
        #expect(clock.sample(at:200,enabled:true) == .still)
    }

    @Test func napStopsAnActiveBurstImmediatelyAndHeadOnlyPosesRemainStill() {
        let pet=PetModel(preferences:nil); pet.reduceMotion=false; pet.stayOnDesktop()
        var time: TimeInterval = 10
        for _ in 0..<400 {
            pet.updateTail(at:time,visible:true)
            if pet.tailMotion.twist != 0 { break }; time += 0.04
        }
        #expect(pet.tailMotion.twist != 0)
        pet.startNap(at:time)
        #expect(pet.tailMotion == .still && pet.napFrame > 0)
        pet.touchPet(at:time+1)
        for i in 0..<55 { let t=time+1+Double(i)/25; pet.advanceNap(at:t); pet.updateTail(at:t,visible:true); #expect(pet.tailMotion == .still) }
        pet.dock()
        for i in 0..<300 { pet.updateTail(at:time+5+Double(i)/25,visible:true); #expect(pet.tailMotion == .still) }
        pet.hover(true); pet.updateTail(at:time+20,visible:true); #expect(pet.tailMotion == .still)
        pet.stayOnDesktop(); pet.reduceMotion=true
        for i in 0..<300 { pet.updateTail(at:time+21+Double(i)/25,visible:true); #expect(pet.tailMotion == .still) }
    }

    private func pixels(_ bitmap:NSBitmapImageRep) -> [UInt8] {
        let w=bitmap.pixelsWide,h=bitmap.pixelsHigh
        var result=[UInt8](repeating:0,count:w*h*4)
        result.withUnsafeMutableBytes { bytes in
            let ctx=CGContext(data:bytes.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(bitmap.cgImage!,in:CGRect(x:0,y:0,width:w,height:h))
        }
        return result
    }

    @Test(arguments: PetCoat.allCases)
    func onlyTheRegisteredTailAreaChangesAndCornerCacheHonoursTheTail(_ coat:PetCoat) throws {
        let url=try #require(Bundle.module.url(forResource:"tail-twitch",withExtension:"json",subdirectory:"Heads"))
        let rows=try JSONDecoder().decode([[Int]].self,from:Data(contentsOf:url))
        for i in [0,1,13,24,25,48,75,129,130,153] {
            let walking=i<25
            func bitmap(_ level:Int) -> NSBitmapImageRep {
                if walking { return AwakeTailArt.walking(coat,i==0 ? nil:i-1,twist:level) }
                return AwakeTailArt.climbing(coat,i-25,twist:level)
            }
            let base=bitmap(0), original=pixels(base), row=rows[i]
            for k in [-2,2] {
                let other=pixels(bitmap(k)); var changed=0, escaped=false
                for y in 0..<base.pixelsHigh { for x in 0..<base.pixelsWide {
                    let off=4*(y*base.pixelsWide+x)
                    if (0..<4).contains(where:{ abs(Int(original[off+$0])-Int(other[off+$0]))>1 }) {
                        changed += 1
                        if x<row[0] || x>=row[0]+row[2] || y<row[1] || y>=row[1]+row[3] { escaped=true }
                    }
                } }
                #expect(changed>10 && !escaped)
            }
        }
        let blend=RimBlend(wallRight:true,walkRight:false,ceiling:true,walkOffsetPixels:0,step:4)
        let a=pixels(ScreenRimArtwork.sprite(coat:coat,blend:blend,twist:-2))
        let b=pixels(ScreenRimArtwork.sprite(coat:coat,blend:blend,twist:2))
        #expect(a != b)
    }
}
