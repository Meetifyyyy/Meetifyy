import { forwardRef } from 'react';
import styles from './GlassPill.module.css';

/**
 * A surface in the menus' solid liquid glass.
 *
 *   <GlassPill>…two buttons…</GlassPill>                  a pill holding controls
 *   <GlassPill as="button" shape="circle" …>icon</GlassPill>  a round glass button
 *
 * Marked `data-glass`, so a parent's own button styling can skip it.
 * Paint only: size, padding and gap come from the caller's `className`.
 *
 * @param {object} props
 * @param {React.ElementType} [props.as='div'] the element to render
 * @param {'pill'|'circle'} [props.shape='pill']
 * @param {'neutral'|'primary'|'translucent'} [props.tone='neutral'] primary: the glass over the brand gradient; translucent: the theme's glass at 50%, for controls over a photo
 * @param {string} [props.className]
 */
const GlassPill = forwardRef(function GlassPill(
  { as: Tag = 'div', shape = 'pill', tone = 'neutral', className = '', ...rest },
  ref,
) {
  const shapeClass = shape === 'circle' ? styles.circle : styles.pill;
  const toneClass = tone === 'primary' ? styles.primary : tone === 'translucent' ? styles.translucent : '';
  return <Tag ref={ref} className={`${styles.glass} ${shapeClass} ${toneClass} ${className}`.replace(/\s+/g, ' ').trim()} data-glass="" {...rest} />;
});

export default GlassPill;

/**
 * The round glass surface as plain classes, for a control that keeps its own
 * element (a <Link>, a button with its own sizing). Spread with the attribute:
 *   className={`${styles.myBtn} ${GLASS_CIRCLE}`} data-glass=""
 */
export const GLASS_CIRCLE = `${styles.glass} ${styles.circle}`;
