import AppKit

@main struct LayoutTests {
    static func main() {
        let frame = CGRect(x:-1480,y:-300,width:1200,height:830)
        for height: CGFloat in [32,64,110] {
            for y in stride(from:frame.minY-50, through:frame.maxY+50, by:1) {
                let shades = Ruler.shades(frame:frame,center:y,height:height)
                precondition(shades[0].minY == frame.minY && shades[1].maxY == frame.maxY)
                precondition(shades[1].minY - shades[0].maxY == height)
                precondition(shades.allSatisfy { $0.minX == frame.minX && $0.width == frame.width })
            }
        }
        let paragraph=CGRect(x:20,y:110,width:330,height:48)
        let window=CGRect(x:0,y:0,width:510,height:480)
        let screen=CGRect(x:0,y:0,width:1440,height:900)
        precondition(FocusSurface.coverage(paragraph:paragraph,window:window,screen:screen,full:false,opacity:68)==window)
        precondition(FocusSurface.coverage(paragraph:paragraph,window:window,screen:screen,full:true,opacity:68)==screen)
        precondition(FocusSurface.coverage(paragraph:paragraph,window:window,screen:screen,full:true,opacity:0)==paragraph)
        precondition(PageInk.ranges("👋。👋。3.14 很好。").map(\.location) == [0,3,6])
        print("Passed layout and UTF-16 checks")
    }
}
