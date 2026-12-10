"""Map the red articulated rig's existing paint slots to the flat sesame coat."""

FUR = '#a3907b'
CREAM = '#fff9ef'
INK = '#4c4038'
PALETTE = {
    '#f3b546': FUR, '#f6bb4e': FUR, '#f8c460': FUR, '#d99e43': FUR,
    '#eecab1': '#e2c2a3', '#f6ddc9': '#f4e1ce', '#fff0d9': '#f2ddc1',
    '#fbf7f0': CREAM, '#e7dfd4': CREAM, '#f4eee4': CREAM,
    '#503727': INK, '#48372f': INK, '#654731': INK, '#b97e38': '#786759',
    'url(#muzzle)': CREAM, 'url(#depth-foreleg)': FUR,
}


def recolor(root):
    """Preserve the beret, eyes, mouth, geometry and occlusion masks."""
    for node in root.iter():
        for attribute in ('fill', 'stroke', 'stop-color'):
            paint = node.get(attribute)
            if paint in PALETTE:
                node.set(attribute, PALETTE[paint])
            elif paint == '#30282a' and node.get('d', '').startswith(('M254 ', 'M225.4 ')):
                node.set(attribute, INK)
    return root
