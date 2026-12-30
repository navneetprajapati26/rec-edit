// A screenshot of the whole app window. Small screens get the 1240 px copy.
export default function Shot({name,alt,sizes='(max-width: 1280px) 92vw, 1180px',...rest}){
  const src='./shots/'+name;
  return <img src={src+'.webp'} srcSet={`${src}-1240.webp 1240w, ${src}.webp 2480w`} sizes={sizes} width="2480" height="1560" alt={alt} loading="lazy" decoding="async" {...rest}/>;
}

// A detail cut from one of the screenshots, shown at its own size.
export function Crop({name,width,height,alt,className}){
  return <img className={className} src={`./shots/crop-${name}.webp`} width={width} height={height} alt={alt} loading="lazy" decoding="async"/>;
}
